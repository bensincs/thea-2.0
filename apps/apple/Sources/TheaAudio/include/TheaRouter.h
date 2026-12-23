#import <CoreAudio/CoreAudio.h>
#import <Foundation/Foundation.h>
#import <WebRTC/WebRTC.h>
#import "TheaRing.h"
NS_ASSUME_NONNULL_BEGIN

/// Live audio routing between real devices, Thea's virtual devices and her voice call.
///
///   Thea Mic      = microphone + Thea
///   real speaker  = Thea Speaker (the meeting) + Thea
///   Thea hears    = microphone + the meeting, never herself
@interface TheaRouter : NSObject
@property(nonatomic, readonly) BOOL running;
/// Whether apps recording "Thea Mic" hear Thea. You always hear her.
@property(atomic) BOOL othersHearThea;
@property(atomic) BOOL theaHearsMeeting;
/// Peak levels since the last read, 0...1.
- (float)takeMicrophoneLevel;
- (float)takeMeetingLevel;
/// Milliseconds of speech-level sound since the last read, from your microphone and from the other app.
- (double)takeMicrophoneSound;
- (double)takeMeetingSound;
/// Pass 0 for either feed to leave that virtual device out.
- (BOOL)startWithMicrophone:(AudioDeviceID)microphone speaker:(AudioDeviceID)speaker micFeed:(AudioDeviceID)micFeed speakerFeed:(AudioDeviceID)speakerFeed error:(NSError **)error;
- (void)stop;
/// A WebRTC factory whose microphone and speaker are this router.
- (RTCPeerConnectionFactory *)makeFactory;
@end
NS_ASSUME_NONNULL_END
