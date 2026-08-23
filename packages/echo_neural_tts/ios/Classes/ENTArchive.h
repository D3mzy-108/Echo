#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Streaming tar.bz2 extraction.
///
/// Streams rather than buffering: a voice is a ~64MB archive expanding to
/// ~78MB, and decoding that in memory peaks near 140MB and gets the app
/// killed. Decompressed bytes are pulled on demand and written straight out,
/// so peak memory is a pair of fixed buffers.
@interface ENTArchive : NSObject

/// Extracts @c archivePath into @c destDir. Returns NO and populates
/// @c error on failure. Blocking — call it off the main thread.
+ (BOOL)extractTarBz2AtPath:(NSString *)archivePath
                toDirectory:(NSString *)destDir
                      error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
