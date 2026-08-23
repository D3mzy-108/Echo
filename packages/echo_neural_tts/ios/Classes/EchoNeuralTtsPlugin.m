#import "EchoNeuralTtsPlugin.h"

#import "ENTArchive.h"
#import "ENTPcmPlayer.h"

@implementation EchoNeuralTtsPlugin {
    ENTPcmPlayer *_player;
}

+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
    FlutterMethodChannel *channel =
        [FlutterMethodChannel methodChannelWithName:@"echo_neural_tts"
                                    binaryMessenger:[registrar messenger]];
    EchoNeuralTtsPlugin *instance = [[EchoNeuralTtsPlugin alloc] init];
    [registrar addMethodCallDelegate:instance channel:channel];
}

- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _player = [[ENTPcmPlayer alloc] init];
    }
    return self;
}

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
    if ([@"extractTarBz2" isEqualToString:call.method]) {
        NSString *archive = call.arguments[@"archive"];
        NSString *destDir = call.arguments[@"destDir"];
        if (archive == nil || destDir == nil) {
            result([FlutterError errorWithCode:@"args"
                                       message:@"archive and destDir required"
                                       details:nil]);
            return;
        }
        // ~78MB of writes; never on the platform thread.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSError *error = nil;
            const BOOL ok = [ENTArchive extractTarBz2AtPath:archive
                                                toDirectory:destDir
                                                      error:&error];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (ok) {
                    result(@YES);
                } else {
                    result([FlutterError
                        errorWithCode:@"extract"
                              message:error.localizedDescription ?: @"extract failed"
                              details:nil]);
                }
            });
        });
        return;
    }

    if ([@"pcmPlay" isEqualToString:call.method]) {
        FlutterStandardTypedData *pcm = call.arguments[@"pcm"];
        NSNumber *sampleRate = call.arguments[@"sampleRate"];
        if (pcm == nil || sampleRate == nil) {
            result([FlutterError errorWithCode:@"args"
                                       message:@"pcm and sampleRate required"
                                       details:nil]);
            return;
        }
        // `usage` is an Android AudioAttributes constant and has no iOS
        // equivalent; ducking is handled by the audio session category.
        NSNumber *manage = call.arguments[@"manageAudioSession"];
        [_player play:pcm.data
             sampleRate:sampleRate.intValue
          manageSession:(manage == nil ? YES : manage.boolValue)
             completion:^(BOOL completed) {
            dispatch_async(dispatch_get_main_queue(), ^{
                result(@(completed));
            });
        }];
        return;
    }

    if ([@"pcmStop" isEqualToString:call.method]) {
        [_player stop];
        result(nil);
        return;
    }

    result(FlutterMethodNotImplemented);
}

@end
