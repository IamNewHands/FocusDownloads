#import "FDMJSON.h"
#import <CoreFoundation/CoreFoundation.h>
#import <math.h>
#import <limits.h>
#import <stdlib.h>
#import <string.h>

NSUInteger const FDMJSONMaxDepth = 32;
NSUInteger const FDMJSONMaxBytes = 32 * 1024 * 1024;

typedef struct {
    const uint8_t *bytes;
    NSUInteger length;
    NSUInteger index;
    NSUInteger depth;
    NSUInteger maxDepth;
} FDMScanner;

static NSError *FDMJSONError(NSString *message) {
    return [NSError errorWithDomain:@"FocusDM.JSON" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

static void FDMScanWhitespace(FDMScanner *scanner) {
    while (scanner->index < scanner->length) {
        uint8_t c = scanner->bytes[scanner->index];
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r') scanner->index++;
        else break;
    }
}

static BOOL FDMScanLiteral(FDMScanner *scanner, const char *literal) {
    NSUInteger length = strlen(literal);
    if (scanner->length - scanner->index < length) return NO;
    for (NSUInteger i = 0; i < length; i++) {
        if (scanner->bytes[scanner->index + i] != (uint8_t)literal[i]) return NO;
    }
    scanner->index += length;
    return YES;
}

static NSNumber *FDMScanNumber(FDMScanner *scanner) {
    NSUInteger start = scanner->index;
    if (scanner->index < scanner->length && scanner->bytes[scanner->index] == '-') scanner->index++;
    NSUInteger integerStart = scanner->index;
    NSUInteger digits = 0;
    while (scanner->index < scanner->length && scanner->bytes[scanner->index] >= '0' && scanner->bytes[scanner->index] <= '9') {
        scanner->index++;
        digits++;
    }
    if (!digits) return nil;
    if (digits > 1 && scanner->bytes[integerStart] == '0') return nil;
    BOOL fractional = NO;
    if (scanner->index < scanner->length && scanner->bytes[scanner->index] == '.') {
        fractional = YES;
        scanner->index++;
        NSUInteger fraction = 0;
        while (scanner->index < scanner->length && scanner->bytes[scanner->index] >= '0' && scanner->bytes[scanner->index] <= '9') {
            scanner->index++;
            fraction++;
        }
        if (!fraction) return nil;
    }
    if (scanner->index < scanner->length && (scanner->bytes[scanner->index] == 'e' || scanner->bytes[scanner->index] == 'E')) {
        fractional = YES;
        scanner->index++;
        if (scanner->index < scanner->length && (scanner->bytes[scanner->index] == '+' || scanner->bytes[scanner->index] == '-')) scanner->index++;
        NSUInteger exponent = 0;
        while (scanner->index < scanner->length && scanner->bytes[scanner->index] >= '0' && scanner->bytes[scanner->index] <= '9') {
            scanner->index++;
            exponent++;
        }
        if (!exponent) return nil;
    }
    if (!fractional) {
        BOOL negative = scanner->bytes[start] == '-';
        unsigned long long integer = 0;
        for (NSUInteger i = integerStart; i < integerStart + digits; i++) {
            unsigned digit = scanner->bytes[i] - '0';
            if (integer > (ULLONG_MAX - digit) / 10) return nil;
            integer = integer * 10 + digit;
        }
        if (negative) {
            if (integer > (unsigned long long)LLONG_MAX + 1ULL) return nil;
            if (integer == (unsigned long long)LLONG_MAX + 1ULL) return @(LLONG_MIN);
            return @(-(long long)integer);
        }
        return @(integer);
    }
    NSString *text = [[NSString alloc] initWithBytes:scanner->bytes + start length:scanner->index - start encoding:NSUTF8StringEncoding];
    if (!text) return nil;
    NSDecimalNumber *number = [NSDecimalNumber decimalNumberWithString:text locale:@{NSLocaleDecimalSeparator: @"."}];
    if ([number isEqual:NSDecimalNumber.notANumber] || !isfinite(number.doubleValue)) return nil;
    return number;
}

typedef struct {
    unichar *chars;
    NSUInteger length;
    NSUInteger capacity;
} FDMUnicharBuffer;

static BOOL FDMUnicharBufferReserve(FDMUnicharBuffer *buffer, NSUInteger extra) {
    if (extra <= buffer->capacity - buffer->length) return YES;
    NSUInteger needed = buffer->length + extra;
    NSUInteger capacity = buffer->capacity ? buffer->capacity : 64;
    while (capacity < needed) {
        if (capacity > NSUIntegerMax / 2) return NO;
        capacity *= 2;
    }
    unichar *chars = realloc(buffer->chars, capacity * sizeof(unichar));
    if (!chars) return NO;
    buffer->chars = chars;
    buffer->capacity = capacity;
    return YES;
}

static BOOL FDMUnicharBufferAppend(FDMUnicharBuffer *buffer, const unichar *chars, NSUInteger length) {
    if (!length) return YES;
    if (!FDMUnicharBufferReserve(buffer, length)) return NO;
    memcpy(buffer->chars + buffer->length, chars, length * sizeof(unichar));
    buffer->length += length;
    return YES;
}

static BOOL FDMUnicharBufferAppendASCII(FDMUnicharBuffer *buffer, const char *text) {
    NSUInteger length = strlen(text);
    if (!FDMUnicharBufferReserve(buffer, length)) return NO;
    for (NSUInteger i = 0; i < length; i++) buffer->chars[buffer->length + i] = (unichar)(unsigned char)text[i];
    buffer->length += length;
    return YES;
}

static BOOL FDMUnicharBufferAppendString(FDMUnicharBuffer *buffer, NSString *string) {
    NSUInteger length = string.length;
    if (!FDMUnicharBufferReserve(buffer, length)) return NO;
    if (length) [string getCharacters:buffer->chars + buffer->length range:NSMakeRange(0, length)];
    buffer->length += length;
    return YES;
}

static BOOL FDMUnicharBufferAppendUnit(FDMUnicharBuffer *buffer, unichar unit) {
    return FDMUnicharBufferAppend(buffer, &unit, 1);
}

static BOOL FDMUnicharBufferAppendCodePoint(FDMUnicharBuffer *buffer, uint32_t code) {
    if (code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)) return NO;
    if (code <= 0xFFFF) return FDMUnicharBufferAppendUnit(buffer, (unichar)code);
    uint32_t value = code - 0x10000;
    unichar pair[2] = {(unichar)(0xD800 + (value >> 10)), (unichar)(0xDC00 + (value & 0x3FF))};
    return FDMUnicharBufferAppend(buffer, pair, 2);
}

static BOOL FDMReadHex4(FDMScanner *scanner, uint32_t *out) {
    if (scanner->index + 4 > scanner->length) return NO;
    uint32_t unit = 0;
    for (NSUInteger i = 0; i < 4; i++) {
        uint8_t digit = scanner->bytes[scanner->index++];
        unit <<= 4;
        if (digit >= '0' && digit <= '9') unit |= (uint32_t)(digit - '0');
        else if (digit >= 'a' && digit <= 'f') unit |= (uint32_t)(digit - 'a' + 10);
        else if (digit >= 'A' && digit <= 'F') unit |= (uint32_t)(digit - 'A' + 10);
        else return NO;
    }
    *out = unit;
    return YES;
}

static BOOL FDMReadUTF8(FDMScanner *scanner, uint32_t *out) {
    if (scanner->index >= scanner->length) return NO;
    uint8_t first = scanner->bytes[scanner->index++];
    if (first < 0x80) { *out = first; return YES; }
    uint32_t code = 0;
    NSUInteger extra = 0;
    uint32_t minimum = 0;
    if ((first & 0xE0) == 0xC0) { code = first & 0x1Fu; extra = 1; minimum = 0x80; }
    else if ((first & 0xF0) == 0xE0) { code = first & 0x0Fu; extra = 2; minimum = 0x800; }
    else if ((first & 0xF8) == 0xF0) { code = first & 0x07u; extra = 3; minimum = 0x10000; }
    else return NO;
    if (scanner->index + extra > scanner->length) return NO;
    for (NSUInteger i = 0; i < extra; i++) {
        uint8_t next = scanner->bytes[scanner->index++];
        if ((next & 0xC0) != 0x80) return NO;
        code = (code << 6) | (uint32_t)(next & 0x3F);
    }
    if (code < minimum || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)) return NO;
    *out = code;
    return YES;
}

static NSString *FDMScanString(FDMScanner *scanner) {
    if (scanner->index >= scanner->length || scanner->bytes[scanner->index] != '"') return nil;
    scanner->index++;
    FDMUnicharBuffer out = {0};
    while (scanner->index < scanner->length) {
        uint8_t c = scanner->bytes[scanner->index];
        if (c == '"') {
            scanner->index++;
            NSString *result = out.length ? [NSString stringWithCharacters:out.chars length:out.length] : @"";
            free(out.chars);
            return result;
        }
        if (c == 0x5C) {
            scanner->index++;
            if (scanner->index >= scanner->length) { free(out.chars); return nil; }
            uint8_t escape = scanner->bytes[scanner->index++];
            unichar unit = 0;
            switch (escape) {
                case '"': unit = '"'; break;
                case 0x5C: unit = 0x5C; break;
                case '/': unit = '/'; break;
                case 'b': unit = 0x08; break;
                case 'f': unit = 0x0C; break;
                case 'n': unit = 0x0A; break;
                case 'r': unit = 0x0D; break;
                case 't': unit = 0x09; break;
                case 'u': {
                    uint32_t code = 0;
                    if (!FDMReadHex4(scanner, &code)) { free(out.chars); return nil; }
                    if (code >= 0xD800 && code <= 0xDBFF) {
                        if (scanner->index + 2 > scanner->length || scanner->bytes[scanner->index] != 0x5C || scanner->bytes[scanner->index + 1] != 'u') { free(out.chars); return nil; }
                        scanner->index += 2;
                        uint32_t low = 0;
                        if (!FDMReadHex4(scanner, &low)) { free(out.chars); return nil; }
                        if (low < 0xDC00 || low > 0xDFFF) { free(out.chars); return nil; }
                        code = 0x10000u + ((code - 0xD800u) << 10) + (low - 0xDC00u);
                    } else if (code >= 0xDC00 && code <= 0xDFFF) {
                        free(out.chars);
                        return nil;
                    }
                    if (!FDMUnicharBufferAppendCodePoint(&out, code)) { free(out.chars); return nil; }
                    continue;
                }
                default: free(out.chars); return nil;
            }
            if (!FDMUnicharBufferAppendUnit(&out, unit)) { free(out.chars); return nil; }
            continue;
        }
        uint32_t code = 0;
        if (!FDMReadUTF8(scanner, &code) || code < 0x20) { free(out.chars); return nil; }
        if (!FDMUnicharBufferAppendCodePoint(&out, code)) { free(out.chars); return nil; }
    }
    free(out.chars);
    return nil;
}

static id FDMScanValue(FDMScanner *scanner, NSError **error);

static NSArray *FDMScanArray(FDMScanner *scanner, NSError **error) {
    scanner->index++;
    NSMutableArray *result = [NSMutableArray array];
    FDMScanWhitespace(scanner);
    if (scanner->index < scanner->length && scanner->bytes[scanner->index] == ']') { scanner->index++; return [result copy]; }
    while (YES) {
        id element = FDMScanValue(scanner, error);
        if (!element) return nil;
        [result addObject:element];
        FDMScanWhitespace(scanner);
        if (scanner->index >= scanner->length) { if (error) *error = FDMJSONError(@"数组未闭合"); return nil; }
        uint8_t c = scanner->bytes[scanner->index++];
        if (c == ']') return [result copy];
        if (c != ',') { if (error) *error = FDMJSONError(@"数组分隔符无效"); return nil; }
        FDMScanWhitespace(scanner);
    }
}

static NSDictionary *FDMScanObject(FDMScanner *scanner, NSError **error) {
    scanner->index++;
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *keys = [NSMutableSet set];
    FDMScanWhitespace(scanner);
    if (scanner->index < scanner->length && scanner->bytes[scanner->index] == '}') { scanner->index++; return [result copy]; }
    while (YES) {
        FDMScanWhitespace(scanner);
        NSString *key = FDMScanString(scanner);
        if (!key) { if (error) *error = FDMJSONError(@"对象键名无效"); return nil; }
        if ([keys containsObject:key]) { if (error) *error = FDMJSONError([NSString stringWithFormat:@"对象存在重复键：%@", key]); return nil; }
        [keys addObject:key];
        FDMScanWhitespace(scanner);
        if (scanner->index >= scanner->length || scanner->bytes[scanner->index] != ':') { if (error) *error = FDMJSONError(@"对象缺少冒号"); return nil; }
        scanner->index++;
        id value = FDMScanValue(scanner, error);
        if (!value) return nil;
        result[key] = value;
        FDMScanWhitespace(scanner);
        if (scanner->index >= scanner->length) { if (error) *error = FDMJSONError(@"对象未闭合"); return nil; }
        uint8_t c = scanner->bytes[scanner->index++];
        if (c == '}') return [result copy];
        if (c != ',') { if (error) *error = FDMJSONError(@"对象分隔符无效"); return nil; }
    }
}

static id FDMScanValue(FDMScanner *scanner, NSError **error) {
    FDMScanWhitespace(scanner);
    if (scanner->index >= scanner->length) { if (error) *error = FDMJSONError(@"JSON 内容为空或提前结束"); return nil; }
    uint8_t c = scanner->bytes[scanner->index];
    if (c == '{' || c == '[') {
        if (scanner->depth >= scanner->maxDepth) { if (error) *error = FDMJSONError(@"JSON 嵌套层级超出上限"); return nil; }
        scanner->depth++;
        id value = c == '{' ? (id)FDMScanObject(scanner, error) : (id)FDMScanArray(scanner, error);
        scanner->depth--;
        return value;
    }
    if (c == '"') {
        NSString *string = FDMScanString(scanner);
        if (!string) { if (error) *error = FDMJSONError(@"字符串无效"); return nil; }
        return string;
    }
    if (c == 't') { if (FDMScanLiteral(scanner, "true")) return @YES; if (error) *error = FDMJSONError(@"字面量无效"); return nil; }
    if (c == 'f') { if (FDMScanLiteral(scanner, "false")) return @NO; if (error) *error = FDMJSONError(@"字面量无效"); return nil; }
    if (c == 'n') { if (FDMScanLiteral(scanner, "null")) return NSNull.null; if (error) *error = FDMJSONError(@"字面量无效"); return nil; }
    if (c == '-' || (c >= '0' && c <= '9')) {
        NSNumber *number = FDMScanNumber(scanner);
        if (!number) { if (error) *error = FDMJSONError(@"数字格式无效"); return nil; }
        return number;
    }
    if (error) *error = FDMJSONError(@"JSON 含不支持的字面量（不接受 NaN/Infinity）");
    return nil;
}

id FDMJSONParseDataBounded(NSData *data, NSUInteger maxDepth, NSUInteger maxBytes, NSError **error) {
    if (![data isKindOfClass:NSData.class]) { if (error) *error = FDMJSONError(@"输入不是字节数据"); return nil; }
    if (data.length > maxBytes) { if (error) *error = FDMJSONError(@"JSON 字节数超出上限"); return nil; }
    FDMScanner scanner = {.bytes = data.bytes, .length = data.length, .index = 0, .depth = 0, .maxDepth = maxDepth};
    id value = FDMScanValue(&scanner, error);
    if (!value) return nil;
    FDMScanWhitespace(&scanner);
    if (scanner.index != scanner.length) { if (error) *error = FDMJSONError(@"JSON 结尾存在多余内容"); return nil; }
    return value;
}

id FDMJSONParseData(NSData *data, NSError **error) {
    return FDMJSONParseDataBounded(data, FDMJSONMaxDepth, FDMJSONMaxBytes, error);
}

static BOOL FDMAppendHex4(FDMUnicharBuffer *out, unichar value) {
    static const char digits[] = "0123456789abcdef";
    for (int shift = 12; shift >= 0; shift -= 4) {
        if (!FDMUnicharBufferAppendUnit(out, (unichar)digits[(value >> shift) & 0xF])) return NO;
    }
    return YES;
}

static BOOL FDMAppendCanonicalString(FDMUnicharBuffer *out, NSString *string) {
    if (!FDMUnicharBufferAppendUnit(out, '"')) return NO;
    NSUInteger length = string.length;
    unichar chunk[256];
    NSUInteger index = 0;
    while (index < length) {
        NSUInteger count = length - index;
        if (count > 256) count = 256;
        [string getCharacters:chunk range:NSMakeRange(index, count)];
        for (NSUInteger i = 0; i < count; i++) {
            unichar c = chunk[i];
            if (c == '"' || c == 0x5C) {
                if (!FDMUnicharBufferAppendUnit(out, 0x5C) || !FDMUnicharBufferAppendUnit(out, c)) return NO;
            } else if (c == 0x0A) {
                if (!FDMUnicharBufferAppendUnit(out, 0x5C) || !FDMUnicharBufferAppendUnit(out, 'n')) return NO;
            } else if (c == 0x0D) {
                if (!FDMUnicharBufferAppendUnit(out, 0x5C) || !FDMUnicharBufferAppendUnit(out, 'r')) return NO;
            } else if (c == 0x09) {
                if (!FDMUnicharBufferAppendUnit(out, 0x5C) || !FDMUnicharBufferAppendUnit(out, 't')) return NO;
            } else if (c == 0x08) {
                if (!FDMUnicharBufferAppendUnit(out, 0x5C) || !FDMUnicharBufferAppendUnit(out, 'b')) return NO;
            } else if (c == 0x0C) {
                if (!FDMUnicharBufferAppendUnit(out, 0x5C) || !FDMUnicharBufferAppendUnit(out, 'f')) return NO;
            } else if (c < 0x20) {
                if (!FDMUnicharBufferAppendUnit(out, 0x5C) || !FDMUnicharBufferAppendUnit(out, 'u') || !FDMAppendHex4(out, c)) return NO;
            } else if (!FDMUnicharBufferAppendUnit(out, c)) {
                return NO;
            }
        }
        index += count;
    }
    return FDMUnicharBufferAppendUnit(out, '"');
}

static BOOL FDMAppendCanonical(FDMUnicharBuffer *out, id value, NSError **error) {
    if ([value isKindOfClass:NSString.class]) {
        return FDMAppendCanonicalString(out, value);
    }
    if ([value isKindOfClass:NSNumber.class]) {
        NSNumber *number = value;
        if (CFGetTypeID((__bridge CFTypeRef)number) == CFBooleanGetTypeID()) {
            return FDMUnicharBufferAppendASCII(out, number.boolValue ? "true" : "false");
        }
        double raw = number.doubleValue;
        if (!isfinite(raw)) { if (error) *error = FDMJSONError(@"数值不是有限数"); return NO; }
        return FDMUnicharBufferAppendString(out, number.stringValue);
    }
    if ([value isKindOfClass:NSArray.class]) {
        if (!FDMUnicharBufferAppendUnit(out, '[')) return NO;
        BOOL first = YES;
        for (id element in value) {
            if (!first && !FDMUnicharBufferAppendUnit(out, ',')) return NO;
            first = NO;
            if (!FDMAppendCanonical(out, element, error)) return NO;
        }
        return FDMUnicharBufferAppendUnit(out, ']');
    }
    if ([value isKindOfClass:NSDictionary.class]) {
        NSDictionary *object = value;
        if (!FDMUnicharBufferAppendUnit(out, '{')) return NO;
        BOOL first = YES;
        for (NSString *key in [object.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            if (![key isKindOfClass:NSString.class]) { if (error) *error = FDMJSONError(@"对象键必须是字符串"); return NO; }
            if (!first && !FDMUnicharBufferAppendUnit(out, ',')) return NO;
            first = NO;
            if (!FDMAppendCanonicalString(out, key)) return NO;
            if (!FDMUnicharBufferAppendUnit(out, ':')) return NO;
            if (!FDMAppendCanonical(out, object[key], error)) return NO;
        }
        return FDMUnicharBufferAppendUnit(out, '}');
    }
    if (value == NSNull.null) return FDMUnicharBufferAppendASCII(out, "null");
    if (error) *error = FDMJSONError(@"不支持的值类型");
    return NO;
}

NSData *FDMJSONCanonicalData(id object, NSError **error) {
    FDMUnicharBuffer out = {0};
    if (!FDMAppendCanonical(&out, object, error)) { free(out.chars); return nil; }
    NSString *text = out.length ? [NSString stringWithCharacters:out.chars length:out.length] : @"";
    free(out.chars);
    return [text dataUsingEncoding:NSUTF8StringEncoding];
}

BOOL FDMJSONIsFiniteNumber(id value) {
    if (![value isKindOfClass:NSNumber.class]) return NO;
    if (CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) return NO;
    return isfinite([value doubleValue]);
}

BOOL FDMJSONNonNegativeInteger(id value, unsigned long long maximum, unsigned long long *out) {
    if (!FDMJSONIsFiniteNumber(value)) return NO;
    NSNumber *number = value;
    if (![number isKindOfClass:NSDecimalNumber.class]) {
        const char *type = number.objCType;
        if (type && (strcmp(type, @encode(unsigned long long)) == 0 || strcmp(type, @encode(unsigned long)) == 0)) {
            unsigned long long result = number.unsignedLongLongValue;
            if (result > maximum) return NO;
            if (out) *out = result;
            return YES;
        }
        if (type && (strcmp(type, @encode(long long)) == 0 || strcmp(type, @encode(long)) == 0 ||
                     strcmp(type, @encode(int)) == 0 || strcmp(type, @encode(short)) == 0)) {
            long long result = number.longLongValue;
            if (result < 0 || (unsigned long long)result > maximum) return NO;
            if (out) *out = (unsigned long long)result;
            return YES;
        }
        double raw = number.doubleValue;
        if (!(raw >= 0) || raw != floor(raw) || raw >= 18446744073709551616.0) return NO;
        unsigned long long result = (unsigned long long)raw;
        if (result > maximum) return NO;
        if (out) *out = result;
        return YES;
    }
    static NSDecimalNumberHandler *handler;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        handler = [NSDecimalNumberHandler decimalNumberHandlerWithRoundingMode:NSRoundPlain scale:0
            raiseOnExactness:NO raiseOnOverflow:NO raiseOnUnderflow:NO raiseOnDivideByZero:NO];
    });
    NSDecimalNumber *decimal = (NSDecimalNumber *)number;
    if ([decimal isEqual:NSDecimalNumber.notANumber] || [decimal compare:NSDecimalNumber.zero] == NSOrderedAscending) return NO;
    NSDecimalNumber *upper = [NSDecimalNumber decimalNumberWithString:[NSString stringWithFormat:@"%llu", maximum]];
    if ([decimal compare:upper] == NSOrderedDescending) return NO;
    if ([decimal compare:[decimal decimalNumberByRoundingAccordingToBehavior:handler]] != NSOrderedSame) return NO;
    unsigned long long result = decimal.unsignedLongLongValue;
    if (result > maximum) return NO;
    if (out) *out = result;
    return YES;
}

BOOL FDMJSONFiniteDouble(id value, double *out) {
    if (!FDMJSONIsFiniteNumber(value)) return NO;
    if (out) *out = [value doubleValue];
    return YES;
}

NSString *FDMJSONStringValue(id value) {
    return [value isKindOfClass:NSString.class] ? value : nil;
}

NSArray *FDMJSONArrayValue(id value) {
    return [value isKindOfClass:NSArray.class] ? value : nil;
}

NSDictionary *FDMJSONObjectValue(id value) {
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}
