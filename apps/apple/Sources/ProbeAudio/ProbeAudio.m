#import "ProbeAudio.h"

@interface ProbeAudioDevice () <RTCAudioDevice>
@end
@implementation ProbeAudioDevice {
    __weak id<RTCAudioDeviceDelegate> _delegate;
    dispatch_queue_t _queue; dispatch_source_t _timer;
    NSMutableData *_pending, *_heard; double _time;
    BOOL _initialized, _playReady, _playing, _recordReady, _recording;
}
- (instancetype)init { if ((self = [super init])) { _queue = dispatch_queue_create("thea.probe.audio", DISPATCH_QUEUE_SERIAL); _pending = [NSMutableData data]; _heard = [NSMutableData data]; } return self; }
- (NSData *)takeHeard { __block NSData *all; dispatch_sync(_queue, ^{ all = [self->_heard copy]; self->_heard.length = 0; }); return all; }
- (RTCPeerConnectionFactory *)makeFactory {
    return [[RTCPeerConnectionFactory alloc] initWithEncoderFactory:[RTCDefaultVideoEncoderFactory new] decoderFactory:[RTCDefaultVideoDecoderFactory new] audioDevice:self];
}
- (void)speak:(NSData *)pcm { dispatch_async(_queue, ^{ [self->_pending appendData:pcm]; }); }
- (void)tick {
    const UInt32 frames = 480; int16_t samples[480] = {0};
    AudioUnitRenderActionFlags flags = 0; AudioTimeStamp stamp = {0}; stamp.mSampleTime = _time; stamp.mHostTime = mach_absolute_time(); stamp.mFlags = kAudioTimeStampSampleHostTimeValid; _time += frames;
    AudioBufferList list; list.mNumberBuffers = 1; list.mBuffers[0].mNumberChannels = 1; list.mBuffers[0].mDataByteSize = sizeof(samples); list.mBuffers[0].mData = samples;
    id<RTCAudioDeviceDelegate> delegate = _delegate;
    if (_recording) {
        NSUInteger size = MIN(_pending.length, sizeof(samples));
        if (size) { memcpy(samples, _pending.bytes, size); [_pending replaceBytesInRange:NSMakeRange(0, size) withBytes:NULL length:0]; }
        delegate.deliverRecordedData(&flags, &stamp, 1, frames, &list, NULL, nil);
    }
    if (_playing) { memset(samples, 0, sizeof(samples)); delegate.getPlayoutData(&flags, &stamp, 0, frames, &list); [_heard appendBytes:samples length:sizeof(samples)]; }
}
- (void)run {
    if (_timer) return;
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, _queue);
    dispatch_source_set_timer(_timer, DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC, 0);
    __weak typeof(self) weak = self; dispatch_source_set_event_handler(_timer, ^{ [weak tick]; }); dispatch_resume(_timer);
}
- (double)deviceInputSampleRate { return 48000; }
- (NSTimeInterval)inputIOBufferDuration { return 0.01; }
- (NSInteger)inputNumberOfChannels { return 1; }
- (NSTimeInterval)inputLatency { return 0; }
- (double)deviceOutputSampleRate { return 48000; }
- (NSTimeInterval)outputIOBufferDuration { return 0.01; }
- (NSInteger)outputNumberOfChannels { return 1; }
- (NSTimeInterval)outputLatency { return 0; }
- (BOOL)isInitialized { return _initialized; }
- (BOOL)initializeWithDelegate:(id<RTCAudioDeviceDelegate>)delegate { _delegate = delegate; _initialized = YES; return YES; }
- (BOOL)terminateDevice { if (_timer) dispatch_source_cancel(_timer); _timer = nil; _initialized = NO; return YES; }
- (BOOL)isPlayoutInitialized { return _playReady; }
- (BOOL)initializePlayout { return _playReady = YES; }
- (BOOL)isPlaying { return _playing; }
- (BOOL)startPlayout { _playing = YES; [self run]; return YES; }
- (BOOL)stopPlayout { _playing = NO; _playReady = NO; return YES; }
- (BOOL)isRecordingInitialized { return _recordReady; }
- (BOOL)initializeRecording { return _recordReady = YES; }
- (BOOL)isRecording { return _recording; }
- (BOOL)startRecording { _recording = YES; [self run]; return YES; }
- (BOOL)stopRecording { _recording = NO; _recordReady = NO; return YES; }
@end

#import <AudioToolbox/AudioToolbox.h>
@implementation ProbeEndpoint { AudioUnit _unit; NSMutableData *_audio; NSLock *_lock; double _phase; AudioBufferList *_list; }
static OSStatus endpointPlay(void *context, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *out) {
    ProbeEndpoint *self = (__bridge ProbeEndpoint *)context; float *left = out->mBuffers[0].mData; const double tone = self.tone;
    [self->_lock lock]; self->_callbacks++;
    const int16_t *pcm = self->_audio.bytes; const NSUInteger held = MIN(frames, self->_audio.length / 2);
    for (UInt32 i = 0; i < frames; i++) { left[i] = i < held ? pcm[i] / 32768.f : 0; if (tone) { left[i] += (float)sin(self->_phase) * 0.3f; self->_phase += tone * 2 * M_PI / 48000; } }
    [self->_audio replaceBytesInRange:NSMakeRange(0, held * 2) withBytes:NULL length:0]; [self->_lock unlock];
    for (UInt32 i = 1; i < out->mNumberBuffers; i++) memcpy(out->mBuffers[i].mData, left, frames * 4);
    return noErr;
}
static OSStatus endpointRecord(void *context, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *ignored) {
    ProbeEndpoint *self = (__bridge ProbeEndpoint *)context; self->_list->mBuffers[0].mDataByteSize = frames * 4;
    const OSStatus status = AudioUnitRender(self->_unit, flags, time, bus, frames, self->_list); if (status) return status;
    [self->_lock lock]; self->_callbacks++; [self->_audio appendBytes:self->_list->mBuffers[0].mData length:frames * 4]; [self->_lock unlock];
    return noErr;
}
- (instancetype)initWithDevice:(UInt32)device input:(BOOL)input {
    if (!(self = [super init])) return nil;
    _audio = [NSMutableData data]; _lock = [NSLock new]; _rate = 48000;
    AudioComponentDescription wanted = { kAudioUnitType_Output, kAudioUnitSubType_HALOutput, kAudioUnitManufacturer_Apple, 0, 0 };
    if (AudioComponentInstanceNew(AudioComponentFindNext(NULL, &wanted), &_unit)) return nil;
    UInt32 on = input, off = !input, size;
    AudioUnitSetProperty(_unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &on, 4);
    AudioUnitSetProperty(_unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &off, 4);
    if (AudioUnitSetProperty(_unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, 4)) return nil;
    AudioStreamBasicDescription hardware = {0}; size = sizeof hardware;
    if (input) { if (AudioUnitGetProperty(_unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hardware, &size)) return nil; _rate = hardware.mSampleRate; }
    AudioStreamBasicDescription client = { .mSampleRate = _rate, .mFormatID = kAudioFormatLinearPCM, .mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved, .mBytesPerPacket = 4, .mFramesPerPacket = 1, .mBytesPerFrame = 4, .mChannelsPerFrame = input ? 1 : 2, .mBitsPerChannel = 32 };
    AudioUnitSetProperty(_unit, kAudioUnitProperty_StreamFormat, input ? kAudioUnitScope_Output : kAudioUnitScope_Input, input ? 1 : 0, &client, sizeof client);
    if (input) { _list = calloc(1, sizeof(AudioBufferList)); _list->mNumberBuffers = 1; _list->mBuffers[0] = (AudioBuffer){ 1, 0, calloc(16384, 4) }; }
    AURenderCallbackStruct callback = { input ? endpointRecord : endpointPlay, (__bridge void *)self };
    AudioUnitSetProperty(_unit, input ? kAudioOutputUnitProperty_SetInputCallback : kAudioUnitProperty_SetRenderCallback, input ? kAudioUnitScope_Global : kAudioUnitScope_Input, 0, &callback, sizeof callback);
    return AudioUnitInitialize(_unit) || AudioOutputUnitStart(_unit) ? nil : self;
}
- (void)speak:(NSData *)pcm { [_lock lock]; [_audio appendData:pcm]; [_lock unlock]; }
- (NSData *)take { [_lock lock]; NSData *all = _callbacks ? [_audio copy] : nil; _audio.length = 0; [_lock unlock]; return all; }
- (void)close { if (_unit) { AudioOutputUnitStop(_unit); AudioUnitUninitialize(_unit); AudioComponentInstanceDispose(_unit); _unit = NULL; } }
- (void)dealloc { [self close]; if (_list) { free(_list->mBuffers[0].mData); free(_list); } }
@end
