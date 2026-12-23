#import <Foundation/Foundation.h>
#import <WebRTC/WebRTC.h>
#import "../../TheaAudio/include/RTCAudioDevice.h"
NS_ASSUME_NONNULL_BEGIN
/// A synthetic microphone and silent speaker, so live checks never open real audio hardware.
@interface ProbeAudioDevice : NSObject
/// Queues 48 kHz mono 16-bit samples as if they had been spoken.
- (void)speak:(NSData *)pcm;
/// What Thea has said since the last call, 48 kHz mono 16-bit.
- (NSData *)takeHeard;
- (RTCPeerConnectionFactory *)makeFactory;
@end

/// Plays into, or records from, one Core Audio device through a raw HAL unit.
@interface ProbeEndpoint : NSObject
- (nullable instancetype)initWithDevice:(UInt32)device input:(BOOL)input;
@property(atomic) double tone;
- (void)speak:(NSData *)pcm;
/// Everything recorded since the last call, 32-bit mono at `rate`. Nil if the device never delivered audio.
- (nullable NSData *)take;
@property(nonatomic, readonly) double rate;
@property(nonatomic, readonly) NSUInteger callbacks;
- (void)close;
@end
NS_ASSUME_NONNULL_END
