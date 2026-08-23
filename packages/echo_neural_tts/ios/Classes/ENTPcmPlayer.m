#import "ENTPcmPlayer.h"

#import <AVFoundation/AVFoundation.h>

@implementation ENTPcmPlayer {
    AVAudioEngine *_engine;
    AVAudioPlayerNode *_player;
    dispatch_queue_t _queue;

    /// Bumped by every play and every stop, so a completion callback that
    /// arrives late for a superseded utterance is ignored.
    NSUInteger _generation;
    BOOL _sessionHeld;
}

- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _queue = dispatch_queue_create("echo_neural_tts.pcm", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)dealloc {
    [self teardown];
}

#pragma mark - playback

- (void)play:(NSData *)pcm
     sampleRate:(int)sampleRate
  manageSession:(BOOL)manageSession
     completion:(void (^)(BOOL))completion {
    dispatch_async(_queue, ^{
        [self teardown];

        const NSUInteger generation = ++self->_generation;
        const NSUInteger frameCount = pcm.length / sizeof(int16_t);
        if (frameCount == 0 || sampleRate <= 0) {
            completion(NO);
            return;
        }

        AVAudioFormat *format =
            [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                             sampleRate:(double)sampleRate
                                               channels:1
                                            interleaved:NO];
        if (format == nil) {
            completion(NO);
            return;
        }

        AVAudioPCMBuffer *buffer =
            [[AVAudioPCMBuffer alloc] initWithPCMFormat:format
                                          frameCapacity:(AVAudioFrameCount)frameCount];
        if (buffer == nil) {
            completion(NO);
            return;
        }
        buffer.frameLength = (AVAudioFrameCount)frameCount;

        // AVAudioPlayerNode wants float samples; the channel carries int16 so
        // that only half as many bytes cross it.
        const int16_t *source = (const int16_t *)pcm.bytes;
        float *destination = buffer.floatChannelData[0];
        for (NSUInteger i = 0; i < frameCount; i++) {
            destination[i] = (float)source[i] / 32768.0f;
        }

        if (manageSession && ![self activateSession]) {
            completion(NO);
            return;
        }

        self->_engine = [[AVAudioEngine alloc] init];
        self->_player = [[AVAudioPlayerNode alloc] init];
        [self->_engine attachNode:self->_player];
        [self->_engine connect:self->_player
                            to:self->_engine.mainMixerNode
                        format:format];

        NSError *startError = nil;
        if (![self->_engine startAndReturnError:&startError]) {
            [self teardown];
            completion(NO);
            return;
        }

        __block BOOL reported = NO;
        void (^report)(BOOL) = ^(BOOL completed) {
            // scheduleBuffer's handler and stop can race; first one wins.
            dispatch_async(self->_queue, ^{
                if (reported) {
                    return;
                }
                reported = YES;
                if (generation == self->_generation) {
                    [self teardown];
                }
                completion(completed);
            });
        };

        // DataPlayedBack fires when the samples have actually been played,
        // rather than merely rendered or consumed by the engine.
        [self->_player scheduleBuffer:buffer
                  completionCallbackType:AVAudioPlayerNodeCompletionDataPlayedBack
                       completionHandler:^(AVAudioPlayerNodeCompletionCallbackType type) {
            report(generation == self->_generation);
        }];
        [self->_player play];
    });
}

- (void)stop {
    dispatch_async(_queue, ^{
        self->_generation++;
        [self teardown];
    });
}

#pragma mark - teardown

/// Always called on _queue.
- (void)teardown {
    if (_player != nil) {
        [_player stop];
        _player = nil;
    }
    if (_engine != nil) {
        [_engine stop];
        _engine = nil;
    }
    [self deactivateSession];
}

- (BOOL)activateSession {
    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *error = nil;
    // Ducks other audio rather than stopping it, matching the Android side's
    // USAGE_ASSISTANCE_ACCESSIBILITY.
    if (![session setCategory:AVAudioSessionCategoryPlayback
                  withOptions:AVAudioSessionCategoryOptionDuckOthers
                        error:&error]) {
        return NO;
    }
    if (![session setActive:YES error:&error]) {
        return NO;
    }
    _sessionHeld = YES;
    return YES;
}

- (void)deactivateSession {
    if (!_sessionHeld) {
        return;
    }
    _sessionHeld = NO;
    [[AVAudioSession sharedInstance]
        setActive:NO
      withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation
            error:NULL];
}

@end
