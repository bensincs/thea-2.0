#import "TheaRouter.h"
#import "RTCAudioDevice.h"
#import <AudioToolbox/AudioToolbox.h>
#import <mach/mach_time.h>

typedef struct { AudioUnit unit; UInt32 channels; AudioBufferList *buffers; float *mono; TheaRing *first, *second; _Atomic float *level; _Atomic double *sound; double rate; } Capture;
#define MAX_FRAMES 8192

static float raise_(_Atomic float *level, const float *samples, UInt32 count) {
    float peak = 0; for (UInt32 i = 0; i < count; i++) { const float v = fabsf(samples[i]); if (v > peak) peak = v; }
    if (peak > atomic_load(level)) atomic_store(level, peak);
    return peak;
}
static OSStatus captured(void *context, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *ignored) {
    Capture *c = context; if (frames > MAX_FRAMES) return noErr;
    for (UInt32 i = 0; i < c->channels; i++) c->buffers->mBuffers[i].mDataByteSize = frames * sizeof(float);
    const OSStatus status = AudioUnitRender(c->unit, flags, time, bus, frames, c->buffers);
    if (status) return status;
    const float *left = c->buffers->mBuffers[0].mData; const float *right = c->channels > 1 ? c->buffers->mBuffers[1].mData : left;
    for (UInt32 i = 0; i < frames; i++) c->mono[i] = (left[i] + right[i]) * 0.5f;
    // Above room noise. Measured before anything is mixed, so it says which side was talking.
    if (raise_(c->level, c->mono, frames) > 0.02f) { double held = atomic_load(c->sound); while (!atomic_compare_exchange_weak(c->sound, &held, held + frames * 1000.0 / c->rate)) {} }
    TheaRingWrite(c->first, c->mono, frames); TheaRingWrite(c->second, c->mono, frames);
    return noErr;
}

@interface TheaRouter () <RTCAudioDevice>
@end
@implementation TheaRouter {
    Capture _microphone, _meeting; AudioUnit _toMeeting, _toSpeaker;
    // Every ring has exactly one writer and one reader.
    TheaRing *_micToMeeting, *_micToThea, *_meetingToSpeaker, *_meetingToThea, *_theaToMeeting, *_theaToSpeaker;
    _Atomic float _micLevel, _meetingLevel; _Atomic double _micSound, _meetingSound;
    __weak id<RTCAudioDeviceDelegate> _delegate; dispatch_queue_t _queue; dispatch_source_t _timer; double _time;
    BOOL _initialized, _playReady, _playing, _recordReady, _recording;
}
- (instancetype)init {
    if ((self = [super init])) {
        TheaRing **rings[] = { &_micToMeeting, &_micToThea, &_meetingToSpeaker, &_meetingToThea, &_theaToMeeting, &_theaToSpeaker };
        for (int i = 0; i < 6; i++) *rings[i] = TheaRingCreate();
        _queue = dispatch_queue_create("thea.audio", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
        self.othersHearThea = YES; self.theaHearsMeeting = YES;
    }
    return self;
}
- (void)dealloc {
    [self stop]; if (_timer) dispatch_source_cancel(_timer);
    TheaRing *rings[] = { _micToMeeting, _micToThea, _meetingToSpeaker, _meetingToThea, _theaToMeeting, _theaToSpeaker };
    for (int i = 0; i < 6; i++) TheaRingFree(rings[i]);
}
- (float)takeMicrophoneLevel { return atomic_exchange(&_micLevel, 0); }
- (float)takeMeetingLevel { return atomic_exchange(&_meetingLevel, 0); }
- (double)takeMicrophoneSound { return atomic_exchange(&_micSound, 0); }
- (double)takeMeetingSound { return atomic_exchange(&_meetingSound, 0); }

#pragma mark Devices

static OSStatus renderToMeeting(void *context, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *out) {
    TheaRouter *self = (__bridge TheaRouter *)context; float *left = out->mBuffers[0].mData;
    memset(left, 0, frames * sizeof(float));
    TheaRingMix(self->_micToMeeting, left, frames, 1);
    TheaRingMix(self->_theaToMeeting, left, frames, self->_othersHearThea ? 1 : 0);
    for (UInt32 i = 0; i < frames; i++) left[i] = fmaxf(-1, fminf(1, left[i]));
    for (UInt32 i = 1; i < out->mNumberBuffers; i++) memcpy(out->mBuffers[i].mData, left, frames * sizeof(float));
    return noErr;
}
static OSStatus renderToSpeaker(void *context, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *out) {
    TheaRouter *self = (__bridge TheaRouter *)context; float *left = out->mBuffers[0].mData;
    memset(left, 0, frames * sizeof(float));
    TheaRingMix(self->_meetingToSpeaker, left, frames, 1);
    TheaRingMix(self->_theaToSpeaker, left, frames, 1);
    for (UInt32 i = 0; i < frames; i++) left[i] = fmaxf(-1, fminf(1, left[i]));
    for (UInt32 i = 1; i < out->mNumberBuffers; i++) memcpy(out->mBuffers[i].mData, left, frames * sizeof(float));
    return noErr;
}
static AudioStreamBasicDescription planar(double rate, UInt32 channels) {
    return (AudioStreamBasicDescription){ .mSampleRate = rate, .mFormatID = kAudioFormatLinearPCM, .mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved, .mBytesPerPacket = 4, .mFramesPerPacket = 1, .mBytesPerFrame = 4, .mChannelsPerFrame = channels, .mBitsPerChannel = 32 };
}
static OSStatus openUnit(AudioUnit *unit, AudioDeviceID device, BOOL input) {
    AudioComponentDescription wanted = { kAudioUnitType_Output, kAudioUnitSubType_HALOutput, kAudioUnitManufacturer_Apple, 0, 0 };
    OSStatus status = AudioComponentInstanceNew(AudioComponentFindNext(NULL, &wanted), unit);
    UInt32 on = input, off = !input, frames = MAX_FRAMES;
    if (!status) status = AudioUnitSetProperty(*unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &on, 4);
    if (!status) status = AudioUnitSetProperty(*unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &off, 4);
    if (!status) status = AudioUnitSetProperty(*unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, sizeof device);
    if (!status) status = AudioUnitSetProperty(*unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &frames, 4);
    return status;
}
- (OSStatus)openCapture:(Capture *)capture device:(AudioDeviceID)device average:(BOOL)average {
    OSStatus status = openUnit(&capture->unit, device, YES);
    AudioStreamBasicDescription hardware = {0}; UInt32 size = sizeof hardware;
    if (!status) status = AudioUnitGetProperty(capture->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hardware, &size);
    if (status) return status;
    if (hardware.mSampleRate <= 0 || !hardware.mChannelsPerFrame) return kAudioUnitErr_FormatNotSupported;
    // A microphone may sit on one channel of an interface, so take the first rather than halving it.
    capture->rate = hardware.mSampleRate;
    capture->channels = average ? MIN(2, hardware.mChannelsPerFrame) : 1;
    AudioStreamBasicDescription client = planar(hardware.mSampleRate, capture->channels);
    status = AudioUnitSetProperty(capture->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &client, sizeof client);
    capture->buffers = calloc(1, sizeof(AudioBufferList) + sizeof(AudioBuffer)); capture->buffers->mNumberBuffers = capture->channels;
    for (UInt32 i = 0; i < capture->channels; i++) capture->buffers->mBuffers[i] = (AudioBuffer){ 1, 0, calloc(MAX_FRAMES, sizeof(float)) };
    capture->mono = calloc(MAX_FRAMES, sizeof(float));
    TheaRingConfigure(capture->first, hardware.mSampleRate); TheaRingConfigure(capture->second, hardware.mSampleRate);
    AURenderCallbackStruct callback = { captured, capture };
    if (!status) status = AudioUnitSetProperty(capture->unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &callback, sizeof callback);
    if (!status) status = AudioUnitInitialize(capture->unit);
    return status ?: AudioOutputUnitStart(capture->unit);
}
- (OSStatus)openPlayback:(AudioUnit *)unit device:(AudioDeviceID)device render:(AURenderCallback)render {
    OSStatus status = openUnit(unit, device, NO);
    AudioStreamBasicDescription client = planar(48000, 2); AURenderCallbackStruct callback = { render, (__bridge void *)self };
    if (!status) status = AudioUnitSetProperty(*unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &client, sizeof client);
    if (!status) status = AudioUnitSetProperty(*unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback, sizeof callback);
    if (!status) status = AudioUnitInitialize(*unit);
    return status ?: AudioOutputUnitStart(*unit);
}
- (BOOL)startWithMicrophone:(AudioDeviceID)microphone speaker:(AudioDeviceID)speaker micFeed:(AudioDeviceID)micFeed speakerFeed:(AudioDeviceID)speakerFeed error:(NSError **)error {
    [self stop];
    _microphone = (Capture){ .first = _micToMeeting, .second = _micToThea, .level = &_micLevel, .sound = &_micSound };
    _meeting = (Capture){ .first = _meetingToSpeaker, .second = _meetingToThea, .level = &_meetingLevel, .sound = &_meetingSound };
    TheaRingConfigure(_theaToMeeting, 48000); TheaRingConfigure(_theaToSpeaker, 48000);
    NSString *failed = @"your speaker";
    OSStatus status = [self openPlayback:&_toSpeaker device:speaker render:renderToSpeaker];
    // Without Thea's virtual devices this is an ordinary call on the chosen microphone and speaker.
    if (!status && micFeed) { failed = @"Thea Mic"; status = [self openPlayback:&_toMeeting device:micFeed render:renderToMeeting]; }
    if (!status && speakerFeed) { failed = @"Thea Speaker"; status = [self openCapture:&_meeting device:speakerFeed average:YES]; }
    if (!status) { failed = @"your microphone"; status = [self openCapture:&_microphone device:microphone average:NO]; }
    _running = !status;
    if (status) {
        [self stop];
        if (error) *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Could not open %@ (error %d).", failed, (int)status] }];
    }
    return !status;
}
static void closeUnit(AudioUnit *unit) { if (!*unit) return; AudioOutputUnitStop(*unit); AudioUnitUninitialize(*unit); AudioComponentInstanceDispose(*unit); *unit = NULL; }
static void closeCapture(Capture *c) {
    closeUnit(&c->unit);
    if (c->buffers) for (UInt32 i = 0; i < c->channels; i++) free(c->buffers->mBuffers[i].mData);
    free(c->buffers); free(c->mono); c->buffers = NULL; c->mono = NULL;
}
- (void)stop { closeCapture(&_microphone); closeCapture(&_meeting); closeUnit(&_toMeeting); closeUnit(&_toSpeaker); _running = NO; }

#pragma mark Thea's voice call

- (RTCPeerConnectionFactory *)makeFactory { return [[RTCPeerConnectionFactory alloc] initWithEncoderFactory:[RTCDefaultVideoEncoderFactory new] decoderFactory:[RTCDefaultVideoDecoderFactory new] audioDevice:self]; }
- (void)tick {
    enum { frames = 480 }; int16_t samples[frames]; float mix[frames] = {0};
    AudioUnitRenderActionFlags flags = 0; AudioTimeStamp stamp = { .mSampleTime = _time, .mHostTime = mach_absolute_time(), .mFlags = kAudioTimeStampSampleHostTimeValid }; _time += frames;
    AudioBufferList list = { 1, { { 1, sizeof samples, samples } } };
    id<RTCAudioDeviceDelegate> delegate = _delegate;
    if (_recording) {
        TheaRingMix(_micToThea, mix, frames, 1);
        TheaRingMix(_meetingToThea, mix, frames, self.theaHearsMeeting ? 1 : 0);
        for (int i = 0; i < frames; i++) samples[i] = (int16_t)(fmaxf(-1, fminf(1, mix[i])) * 32767);
        delegate.deliverRecordedData(&flags, &stamp, 1, frames, &list, NULL, nil);
    }
    if (_playing) {
        memset(samples, 0, sizeof samples);
        if (delegate.getPlayoutData(&flags, &stamp, 0, frames, &list)) return;
        for (int i = 0; i < frames; i++) mix[i] = samples[i] / 32768.f;
        TheaRingWrite(_theaToMeeting, mix, frames); TheaRingWrite(_theaToSpeaker, mix, frames);
    }
}
- (void)run {
    if (_timer) return;
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, _queue);
    dispatch_source_set_timer(_timer, DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC, 0);
    __weak typeof(self) weak = self; dispatch_source_set_event_handler(_timer, ^{ [weak tick]; }); dispatch_resume(_timer);
}
- (void)rest { if (_timer && !_playing && !_recording) { dispatch_source_cancel(_timer); _timer = nil; } }
- (double)deviceInputSampleRate { return 48000; }
- (NSTimeInterval)inputIOBufferDuration { return 0.01; }
- (NSInteger)inputNumberOfChannels { return 1; }
- (NSTimeInterval)inputLatency { return 0.03; }
- (double)deviceOutputSampleRate { return 48000; }
- (NSTimeInterval)outputIOBufferDuration { return 0.01; }
- (NSInteger)outputNumberOfChannels { return 1; }
- (NSTimeInterval)outputLatency { return 0.03; }
- (BOOL)isInitialized { return _initialized; }
- (BOOL)initializeWithDelegate:(id<RTCAudioDeviceDelegate>)delegate { _delegate = delegate; return _initialized = YES; }
- (BOOL)terminateDevice { _playing = _recording = NO; [self rest]; _initialized = NO; return YES; }
- (BOOL)isPlayoutInitialized { return _playReady; }
- (BOOL)initializePlayout { return _playReady = YES; }
- (BOOL)isPlaying { return _playing; }
- (BOOL)startPlayout { _playing = YES; [self run]; return YES; }
- (BOOL)stopPlayout { _playing = _playReady = NO; [self rest]; return YES; }
- (BOOL)isRecordingInitialized { return _recordReady; }
- (BOOL)initializeRecording { return _recordReady = YES; }
- (BOOL)isRecording { return _recording; }
- (BOOL)startRecording { _recording = YES; [self run]; return YES; }
- (BOOL)stopRecording { _recording = _recordReady = NO; [self rest]; return YES; }
@end
