#import "FDMStore.h"

// Bounded history: oldest rows are dropped once this many exist. Live tasks live in
// FDMEngine; history is only the list of past downloads.
static const NSUInteger FDMHistoryRecordLimit = 1000;

@implementation FDMStore {
    dispatch_queue_t _queue;
    NSMutableArray<NSDictionary *> *_records;
    NSMutableDictionary<NSString *, NSDictionary *> *_index;
    NSString *_path;
    BOOL _writable;
    NSUInteger _batchDepth;
    BOOL _notifyPending;
    BOOL _dirty;
    NSArray<NSDictionary *> *_batchSnapshot;
    NSDictionary<NSString *, NSDictionary *> *_batchIndexSnapshot;
}

+ (instancetype)shared {
    static FDMStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ store = [[self alloc] init]; });
    return store;
}

- (instancetype)init {
    if ((self = [super init])) {
        _queue = dispatch_queue_create("FocusDM.history", DISPATCH_QUEUE_SERIAL);
        _path = [FDMDirectory(@"FocusDM") stringByAppendingPathComponent:@"history.json"];
        _records = [NSMutableArray array];
        _index = [NSMutableDictionary dictionary];
        _writable = YES;
        NSError *error = nil;
        id root = FDMReadJSON(_path, &error);
        NSArray *rows = [root isKindOfClass:NSArray.class] ? root : ([root isKindOfClass:NSDictionary.class] ? root[@"records"] : nil);
        if (root && ![rows isKindOfClass:NSArray.class]) {
            _writable = NO;
            FDMLog(@"history unsupported format; original data preserved");
        } else if (!root && [[NSFileManager defaultManager] fileExistsAtPath:_path]) {
            _writable = NO;
            FDMLog(@"history unreadable; original data preserved: %@", error.localizedDescription);
        }
        for (id row in [rows isKindOfClass:NSArray.class] ? rows : @[]) {
            if (!FDMValidStoredRecord(row)) { _writable = NO; continue; }
            NSDictionary *record = FDMImmutableRecord(row);
            [_records addObject:record];
            // First match wins, exactly like the linear scan this index replaces.
            NSString *key = FDMString(record[@"key"]);
            if (key.length && !_index[key]) _index[key] = record;
        }
    }
    return self;
}

- (void)rebuildIndex {
    [_index removeAllObjects];
    for (NSDictionary *row in _records) {
        NSString *key = FDMString(row[@"key"]);
        if (key.length && !_index[key]) _index[key] = row;
    }
}

- (void)removeRecordObject:(NSDictionary *)record {
    NSUInteger position = [_records indexOfObjectIdenticalTo:record];
    if (position == NSNotFound) return;
    [_records removeObjectAtIndex:position];
    NSString *key = FDMString(record[@"key"]);
    if (!key.length || _index[key] != record) return;
    NSDictionary *replacement = nil;
    for (NSDictionary *row in _records) if ([row[@"key"] isEqual:key]) { replacement = row; break; }
    if (replacement) _index[key] = replacement;
    else [_index removeObjectForKey:key];
}

- (NSArray<NSDictionary *> *)records {
    __block NSArray *result;
    dispatch_sync(_queue, ^{ result = [_records copy]; });
    return result;
}

- (NSDictionary *)recordForKey:(NSString *)key {
    if (!key.length) return nil;
    __block NSDictionary *result;
    dispatch_sync(_queue, ^{ result = self->_index[key]; });
    return result;
}

- (BOOL)writeRecords:(NSArray *)records error:(NSError **)error {
    if (!_writable) {
        if (error) *error = FDMError(@"历史文件格式未知或损坏；原文件保留，暂不写入");
        return NO;
    }
    // Keep the legacy array container; v19 fields are additive.
    return FDMWriteJSON(records, _path, error);
}

- (BOOL)upsertRecord:(NSDictionary *)record error:(NSError **)error {
    if (!FDMValidStoredRecord(record)) { if (error) *error = FDMError(@"记录字段类型无效，未写入历史"); return NO; }
    NSString *key = FDMString(record[@"key"]);
    if (!key.length) { if (error) *error = FDMError(@"记录缺少任务身份"); return NO; }
    NSDictionary *immutable = FDMImmutableRecord(record);
    __block BOOL ok = YES;
    __block BOOL notify = NO;
    __block NSError *failure = nil;
    dispatch_sync(_queue, ^{
        NSDictionary *old = self->_index[key];
        if (old && [old isEqual:immutable]) return;
        NSUInteger oldPosition = NSNotFound;
        if (old) {
            oldPosition = [self->_records indexOfObjectIdenticalTo:old];
            if (oldPosition != NSNotFound) [self->_records removeObjectAtIndex:oldPosition];
        }
        [self->_records insertObject:immutable atIndex:0];
        self->_index[key] = immutable;
        NSMutableArray<NSDictionary *> *evicted = [NSMutableArray array];
        while (self->_records.count > FDMHistoryRecordLimit) {
            NSDictionary *victim = self->_records.lastObject;
            [evicted addObject:victim];
            [self removeRecordObject:victim];
        }
        if (self->_batchDepth > 0) {
            // Inside a batch the single write happens at endBatch.
            self->_dirty = YES;
            self->_notifyPending = YES;
            return;
        }
        ok = [self writeRecords:self->_records error:&failure];
        if (!ok) {
            // Disk failed: put memory back exactly as it was, index included.
            [self->_records removeObjectIdenticalTo:immutable];
            if (old) [self->_records insertObject:old atIndex:MIN(oldPosition == NSNotFound ? 0 : oldPosition, self->_records.count)];
            for (NSDictionary *victim in evicted.reverseObjectEnumerator) [self->_records addObject:victim];
            [self rebuildIndex];
            return;
        }
        notify = YES;
    });
    if (!ok && error) *error = failure;
    if (notify) FDMNotifyRecordsChanged();
    return ok;
}

- (BOOL)dropKey:(NSString *)key error:(NSError **)error {
    if (!key.length) return YES;
    __block BOOL ok = YES;
    __block BOOL notify = NO;
    __block NSError *failure = nil;
    dispatch_sync(_queue, ^{
        // Absent keys are the common case (every task start): resolve them from the index
        // without copying or scanning the table.
        if (!self->_index[key]) return;
        NSMutableArray<NSDictionary *> *removed = [NSMutableArray array];
        for (NSInteger index = (NSInteger)self->_records.count - 1; index >= 0; index--) {
            NSDictionary *row = self->_records[(NSUInteger)index];
            if (![row[@"key"] isEqual:key]) continue;
            [removed addObject:@{@"index": @(index), @"row": row}];
            [self->_records removeObjectAtIndex:(NSUInteger)index];
        }
        [self->_index removeObjectForKey:key];
        if (self->_batchDepth > 0) {
            self->_dirty = YES;
            self->_notifyPending = YES;
            return;
        }
        ok = [self writeRecords:self->_records error:&failure];
        if (!ok) {
            for (NSDictionary *entry in removed.reverseObjectEnumerator) {
                NSUInteger position = [entry[@"index"] unsignedIntegerValue];
                [self->_records insertObject:entry[@"row"] atIndex:MIN(position, self->_records.count)];
            }
            [self rebuildIndex];
            return;
        }
        notify = YES;
    });
    if (!ok && error) *error = failure;
    if (notify) FDMNotifyRecordsChanged();
    return ok;
}

- (void)beginBatch {
    dispatch_sync(_queue, ^{
        if (self->_batchDepth == 0) {
            self->_batchSnapshot = [self->_records copy];
            self->_batchIndexSnapshot = [self->_index copy];
            self->_dirty = NO;
        }
        self->_batchDepth += 1;
    });
}

- (void)endBatch {
    __block BOOL notify = NO;
    __block BOOL failed = NO;
    __block NSError *failure = nil;
    dispatch_sync(_queue, ^{
        if (self->_batchDepth > 0) self->_batchDepth -= 1;
        if (self->_batchDepth > 0) return;
        if (self->_dirty) {
            self->_dirty = NO;
            // One coalesced write for the whole batch.
            if (![self writeRecords:self->_records error:&failure]) {
                self->_records = [self->_batchSnapshot mutableCopy];
                self->_index = [self->_batchIndexSnapshot mutableCopy];
                failed = YES;
            }
        }
        self->_batchSnapshot = nil;
        self->_batchIndexSnapshot = nil;
        if (self->_notifyPending) { self->_notifyPending = NO; notify = YES; }
    });
    if (failed) FDMLog(@"history batch write failed; memory rolled back: %@", failure.localizedDescription);
    if (notify) FDMNotifyRecordsChanged();
}
@end
