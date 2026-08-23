#import "ENTArchive.h"

#include <bzlib.h>
#include <stdio.h>

static NSString *const ENTErrorDomain = @"echo_neural_tts.archive";

static const size_t ENTInputBufferSize = 64 * 1024;
static const size_t ENTBlockSize = 512;

/// Tar stores numbers as NUL/space-padded octal text.
static unsigned long long ENTParseOctal(const char *field, size_t length) {
    unsigned long long value = 0;
    size_t i = 0;
    while (i < length && (field[i] == ' ' || field[i] == '\0')) {
        i++;
    }
    for (; i < length; i++) {
        const char c = field[i];
        if (c < '0' || c > '7') {
            break;
        }
        value = (value << 3) + (unsigned long long)(c - '0');
    }
    return value;
}

/// Fixed-width tar fields are not guaranteed to be NUL-terminated.
static NSString *ENTStringFromField(const char *field, size_t length) {
    size_t used = 0;
    while (used < length && field[used] != '\0') {
        used++;
    }
    if (used == 0) {
        return @"";
    }
    NSString *value = [[NSString alloc] initWithBytes:field
                                               length:used
                                             encoding:NSUTF8StringEncoding];
    return value ?: @"";
}

/// Guards against path traversal: an entry named "../.." must not write
/// outside the install directory.
static BOOL ENTIsInsideDirectory(NSString *root, NSString *candidate) {
    NSString *normalisedRoot = [root stringByStandardizingPath];
    if (![normalisedRoot hasSuffix:@"/"]) {
        normalisedRoot = [normalisedRoot stringByAppendingString:@"/"];
    }
    return [[candidate stringByStandardizingPath] hasPrefix:normalisedRoot];
}

@implementation ENTArchive {
    FILE *_file;
    bz_stream _stream;
    BOOL _streamReady;
    BOOL _sourceExhausted;
    BOOL _finished;
    char _input[ENTInputBufferSize];
}

+ (BOOL)extractTarBz2AtPath:(NSString *)archivePath
                toDirectory:(NSString *)destDir
                      error:(NSError **)error {
    ENTArchive *archive = [[ENTArchive alloc] init];
    return [archive extractFrom:archivePath to:destDir error:error];
}

- (void)dealloc {
    [self closeStream];
}

- (void)closeStream {
    if (_streamReady) {
        BZ2_bzDecompressEnd(&_stream);
        _streamReady = NO;
    }
    if (_file != NULL) {
        fclose(_file);
        _file = NULL;
    }
}

- (BOOL)failWith:(NSString *)message error:(NSError **)error {
    if (error != NULL) {
        *error = [NSError errorWithDomain:ENTErrorDomain
                                     code:1
                                 userInfo:@{NSLocalizedDescriptionKey: message}];
    }
    return NO;
}

#pragma mark - bzip2

/// Fills up to `length` bytes, returning how many were produced. A short read
/// means the stream ended. Returns -1 on a decode error.
- (NSInteger)pullInto:(uint8_t *)destination length:(NSUInteger)length {
    NSUInteger produced = 0;
    while (produced < length && !_finished && _streamReady) {
        _stream.next_out = (char *)(destination + produced);
        _stream.avail_out = (unsigned int)(length - produced);

        if (_stream.avail_in == 0 && !_sourceExhausted) {
            const size_t read = fread(_input, 1, ENTInputBufferSize, _file);
            if (read == 0) {
                _sourceExhausted = YES;
            }
            _stream.next_in = _input;
            _stream.avail_in = (unsigned int)read;
        }

        const int rc = BZ2_bzDecompress(&_stream);

        // next_out advanced by however much was written this round; deriving
        // the running total from avail_out keeps the two in step.
        produced = length - _stream.avail_out;

        if (rc == BZ_STREAM_END) {
            // A .tar.bz2 may be several bzip2 streams back to back.
            char *remaining = _stream.next_in;
            const unsigned int remainingCount = _stream.avail_in;
            BZ2_bzDecompressEnd(&_stream);
            _streamReady = NO;

            if (remainingCount == 0 && _sourceExhausted) {
                _finished = YES;
                break;
            }
            memset(&_stream, 0, sizeof(_stream));
            if (BZ2_bzDecompressInit(&_stream, 0, 0) != BZ_OK) {
                return -1;
            }
            _streamReady = YES;
            _stream.next_in = remaining;
            _stream.avail_in = remainingCount;
            continue;
        }

        if (rc != BZ_OK) {
            return -1;
        }
        if (_stream.avail_in == 0 && _sourceExhausted && _stream.avail_out > 0) {
            // Input ran out before the stream ended: truncated archive.
            _finished = YES;
            break;
        }
    }
    return (NSInteger)produced;
}

- (BOOL)pullExactly:(uint8_t *)destination length:(NSUInteger)length {
    const NSInteger produced = [self pullInto:destination length:length];
    return produced >= 0 && (NSUInteger)produced == length;
}

/// Advances past `length` bytes without keeping them.
- (BOOL)skip:(unsigned long long)length {
    uint8_t scratch[ENTInputBufferSize];
    while (length > 0) {
        const NSUInteger step =
            (NSUInteger)MIN((unsigned long long)ENTInputBufferSize, length);
        if (![self pullExactly:scratch length:step]) {
            return NO;
        }
        length -= step;
    }
    return YES;
}

#pragma mark - tar

- (BOOL)extractFrom:(NSString *)archivePath
                 to:(NSString *)destDir
              error:(NSError **)error {
    NSFileManager *files = [NSFileManager defaultManager];
    if (![files createDirectoryAtPath:destDir
          withIntermediateDirectories:YES
                           attributes:nil
                                error:error]) {
        return NO;
    }

    _file = fopen(archivePath.fileSystemRepresentation, "rb");
    if (_file == NULL) {
        return [self failWith:@"could not open the archive" error:error];
    }

    memset(&_stream, 0, sizeof(_stream));
    if (BZ2_bzDecompressInit(&_stream, 0, 0) != BZ_OK) {
        [self closeStream];
        return [self failWith:@"could not start bzip2" error:error];
    }
    _streamReady = YES;

    uint8_t header[ENTBlockSize];
    NSString *pendingLongName = nil;
    BOOL ok = YES;

    while (ok) {
        if (![self pullExactly:header length:ENTBlockSize]) {
            break; // clean end of archive, or truncation
        }

        BOOL blank = YES;
        for (size_t i = 0; i < ENTBlockSize; i++) {
            if (header[i] != 0) {
                blank = NO;
                break;
            }
        }
        if (blank) {
            break; // a blank block terminates the archive
        }

        const char *raw = (const char *)header;
        const unsigned long long size = ENTParseOctal(raw + 124, 12);
        const char type = raw[156];
        const unsigned long long padding =
            (size % ENTBlockSize == 0) ? 0 : (ENTBlockSize - (size % ENTBlockSize));

        NSString *name;
        if (pendingLongName != nil) {
            name = pendingLongName;
            pendingLongName = nil;
        } else {
            name = ENTStringFromField(raw, 100);
            NSString *prefix = ENTStringFromField(raw + 345, 155);
            if (prefix.length > 0) {
                name = [NSString stringWithFormat:@"%@/%@", prefix, name];
            }
        }

        // GNU long name: this entry's body is the next entry's path.
        if (type == 'L') {
            NSMutableData *body = [NSMutableData dataWithLength:(NSUInteger)size];
            if (![self pullExactly:body.mutableBytes length:(NSUInteger)size]) {
                ok = NO;
                break;
            }
            pendingLongName = ENTStringFromField(body.bytes, (size_t)size);
            if (![self skip:padding]) {
                ok = NO;
            }
            continue;
        }

        if (name.length == 0) {
            ok = [self skip:size + padding];
            continue;
        }

        NSString *target = [destDir stringByAppendingPathComponent:name];
        if (!ENTIsInsideDirectory(destDir, target)) {
            ok = [self skip:size + padding];
            continue;
        }

        if (type == '5' || [name hasSuffix:@"/"]) {
            [files createDirectoryAtPath:target
             withIntermediateDirectories:YES
                              attributes:nil
                                   error:NULL];
            ok = [self skip:size + padding];
            continue;
        }

        if (type != '0' && type != '\0') {
            // Links, device nodes, PAX metadata: nothing a voice model needs.
            ok = [self skip:size + padding];
            continue;
        }

        [files createDirectoryAtPath:[target stringByDeletingLastPathComponent]
         withIntermediateDirectories:YES
                          attributes:nil
                               error:NULL];
        [files removeItemAtPath:target error:NULL];
        if (![files createFileAtPath:target contents:nil attributes:nil]) {
            ok = [self failWith:[NSString stringWithFormat:@"could not create %@", name]
                          error:error];
            break;
        }

        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:target];
        if (handle == nil) {
            ok = [self failWith:[NSString stringWithFormat:@"could not write %@", name]
                          error:error];
            break;
        }

        unsigned long long left = size;
        uint8_t chunk[ENTInputBufferSize];
        while (left > 0) {
            const NSUInteger step =
                (NSUInteger)MIN((unsigned long long)ENTInputBufferSize, left);
            if (![self pullExactly:chunk length:step]) {
                ok = [self failWith:@"archive ended mid-file" error:error];
                break;
            }
            @try {
                NSData *slice = [NSData dataWithBytesNoCopy:chunk
                                                     length:step
                                               freeWhenDone:NO];
                [handle writeData:slice];
            } @catch (NSException *exception) {
                ok = [self failWith:exception.reason ?: @"write failed" error:error];
                break;
            }
            left -= step;
        }
        [handle closeFile];

        if (ok && ![self skip:padding]) {
            ok = [self failWith:@"archive ended mid-padding" error:error];
        }
    }

    [self closeStream];
    return ok;
}

@end
