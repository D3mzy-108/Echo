#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Plays 16-bit mono PCM.
///
/// The iOS half of the guarantee that matters: playback completes only once
/// the audio has genuinely been heard, not merely handed to the engine. That
/// is what lets a caller synthesise the next sentence while the current one
/// is still audible.
@interface ENTPcmPlayer : NSObject

/// @c completion receives NO if @c stop cut playback short.
///
/// @param manageSession whether to activate the shared audio session for the
///        duration. Pass NO when the host app already owns one, or the two
///        will fight over activation on every sentence.
- (void)play:(NSData *)pcm
     sampleRate:(int)sampleRate
  manageSession:(BOOL)manageSession
     completion:(void (^)(BOOL completed))completion;

- (void)stop;

@end

NS_ASSUME_NONNULL_END
