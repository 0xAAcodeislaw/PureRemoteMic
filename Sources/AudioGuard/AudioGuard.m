#import "AudioGuard.h"

BOOL PureRemoteTryPlayAudioPlayerNode(AVAudioPlayerNode *player) {
    @try {
        [player play];
        return YES;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

BOOL PureRemoteTryStartAudioEngine(AVAudioEngine *engine, NSError * _Nullable * _Nullable error) {
    @try {
        return [engine startAndReturnError:error];
    } @catch (NSException *exception) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:@"com.pureremotemic.audioguard"
                                         code:-1
                                     userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"AVAudioEngine start exception"}];
        }
        return NO;
    }
}
