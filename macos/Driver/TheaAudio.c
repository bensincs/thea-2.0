// Thea's virtual audio devices (an AudioServerPlugIn loaded by coreaudiod).
//
//   "Thea Mic"      apps record from it;  Thea.app writes to its hidden feed.
//   "Thea Speaker"  apps play to it;      Thea.app reads from its hidden feed.
//
// The driver only moves samples between each pair. All routing and mixing is in the app.
#include <CoreAudio/AudioServerPlugIn.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <string.h>

enum { kMic = 2, kMicFeed, kSpeaker, kSpeakerFeed, kFirstDevice = kMic, kLastDevice = kSpeakerFeed, kStreamOffset = 10 };
#define RATE 48000.0
#define CHANNELS 2
#define RING_FRAMES 65536
#define PERIOD 16384
#define FRAME_BYTES (CHANNELS * sizeof(float))

typedef struct { float data[RING_FRAMES * CHANNELS]; _Atomic int64_t end; } Ring;
static Ring gRings[2];
static AudioServerPlugInHostRef gHost;
static pthread_mutex_t gLock = PTHREAD_MUTEX_INITIALIZER;
static UInt32 gRunning[kLastDevice + 1];
static UInt64 gAnchor;
static double gTicksPerPeriod;
static _Atomic UInt32 gRefs = 1;

static Boolean isDevice(AudioObjectID id) { return id >= kFirstDevice && id <= kLastDevice; }
static Boolean isStream(AudioObjectID id) { return id >= kStreamOffset && isDevice(id - kStreamOffset); }
static Boolean isInput(AudioObjectID device) { return device == kMic || device == kSpeakerFeed; }
static Boolean isHidden(AudioObjectID device) { return device == kMicFeed || device == kSpeakerFeed; }
static Ring *ringFor(AudioObjectID device) { return &gRings[device >= kSpeaker]; }
static CFStringRef nameOf(AudioObjectID device) {
    switch (device) { case kMic: return CFSTR("Thea Mic"); case kMicFeed: return CFSTR("Thea Mic Feed"); case kSpeaker: return CFSTR("Thea Speaker"); default: return CFSTR("Thea Speaker Feed"); }
}
static CFStringRef uidOf(AudioObjectID device) {
    switch (device) { case kMic: return CFSTR("dev.bensinclair.thea.mic"); case kMicFeed: return CFSTR("dev.bensinclair.thea.mic.feed"); case kSpeaker: return CFSTR("dev.bensinclair.thea.speaker"); default: return CFSTR("dev.bensinclair.thea.speaker.feed"); }
}
static AudioStreamBasicDescription format(void) {
    return (AudioStreamBasicDescription){ .mSampleRate = RATE, .mFormatID = kAudioFormatLinearPCM, .mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked, .mBytesPerPacket = FRAME_BYTES, .mFramesPerPacket = 1, .mBytesPerFrame = FRAME_BYTES, .mChannelsPerFrame = CHANNELS, .mBitsPerChannel = 32 };
}

// One table answers "does it exist", "how big" and "what value". `out` is NULL when only the size is wanted.
#define PUT(T, V) do { *size = sizeof(T); if (out) { if (capacity < sizeof(T)) return kAudioHardwareBadPropertySizeError; *(T *)out = (V); } return 0; } while (0)
static OSStatus putList(const AudioObjectID *ids, UInt32 count, UInt32 capacity, UInt32 *size, void *out) {
    if (out) { UInt32 room = capacity / sizeof(AudioObjectID); if (count > room) count = room; memcpy(out, ids, count * sizeof(AudioObjectID)); }
    *size = count * sizeof(AudioObjectID);
    return 0;
}
static OSStatus property(AudioObjectID object, const AudioObjectPropertyAddress *address, UInt32 qualifierSize, const void *qualifier, UInt32 capacity, UInt32 *size, void *out) {
    const AudioObjectPropertyScope scope = address->mScope;
    if (object == kAudioObjectPlugInObject) switch (address->mSelector) {
        case kAudioObjectPropertyBaseClass: PUT(AudioClassID, kAudioObjectClassID);
        case kAudioObjectPropertyClass: PUT(AudioClassID, kAudioPlugInClassID);
        case kAudioObjectPropertyOwner: PUT(AudioObjectID, kAudioObjectUnknown);
        case kAudioObjectPropertyManufacturer: PUT(CFStringRef, CFSTR("Thea"));
        case kAudioPlugInPropertyResourceBundle: PUT(CFStringRef, CFSTR(""));
        case kAudioPlugInPropertyBoxList: *size = 0; return 0;
        case kAudioObjectPropertyOwnedObjects: case kAudioPlugInPropertyDeviceList: { const AudioObjectID all[] = { kMic, kMicFeed, kSpeaker, kSpeakerFeed }; return putList(all, 4, capacity, size, out); }
        case kAudioPlugInPropertyTranslateUIDToBox: PUT(AudioObjectID, kAudioObjectUnknown);
        case kAudioPlugInPropertyTranslateUIDToDevice: {
            AudioObjectID found = kAudioObjectUnknown;
            if (out) { if (qualifierSize != sizeof(CFStringRef) || !qualifier) return kAudioHardwareBadPropertySizeError; for (AudioObjectID id = kFirstDevice; id <= kLastDevice; id++) if (CFEqual(*(CFStringRef *)qualifier, uidOf(id))) found = id; }
            PUT(AudioObjectID, found);
        }
        default: return kAudioHardwareUnknownPropertyError;
    }
    if (isDevice(object)) {
        const Boolean mine = scope == kAudioObjectPropertyScopeGlobal || scope == (isInput(object) ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput);
        const AudioObjectID stream = object + kStreamOffset;
        switch (address->mSelector) {
            case kAudioObjectPropertyBaseClass: PUT(AudioClassID, kAudioObjectClassID);
            case kAudioObjectPropertyClass: PUT(AudioClassID, kAudioDeviceClassID);
            case kAudioObjectPropertyOwner: PUT(AudioObjectID, kAudioObjectPlugInObject);
            case kAudioObjectPropertyName: PUT(CFStringRef, nameOf(object));
            case kAudioObjectPropertyManufacturer: PUT(CFStringRef, CFSTR("Thea"));
            case kAudioDevicePropertyDeviceUID: PUT(CFStringRef, uidOf(object));
            case kAudioDevicePropertyModelUID: PUT(CFStringRef, CFSTR("dev.bensinclair.thea.audio"));
            case kAudioObjectPropertyOwnedObjects: case kAudioDevicePropertyStreams: return putList(&stream, mine ? 1 : 0, capacity, size, out);
            case kAudioObjectPropertyControlList: *size = 0; return 0;
            case kAudioDevicePropertyTransportType: PUT(UInt32, kAudioDeviceTransportTypeVirtual);
            case kAudioDevicePropertyRelatedDevices: return putList(&object, 1, capacity, size, out);
            case kAudioDevicePropertyClockDomain: PUT(UInt32, 0);
            case kAudioDevicePropertyDeviceIsAlive: PUT(UInt32, 1);
            case kAudioDevicePropertyDeviceIsRunning: { pthread_mutex_lock(&gLock); const UInt32 running = gRunning[object] > 0; pthread_mutex_unlock(&gLock); PUT(UInt32, running); }
            case kAudioDevicePropertyDeviceCanBeDefaultDevice: PUT(UInt32, mine && !isHidden(object));
            case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice: PUT(UInt32, 0);
            case kAudioDevicePropertyLatency: case kAudioDevicePropertySafetyOffset: PUT(UInt32, 0);
            case kAudioDevicePropertyNominalSampleRate: PUT(Float64, RATE);
            case kAudioDevicePropertyAvailableNominalSampleRates: PUT(AudioValueRange, ((AudioValueRange){ RATE, RATE }));
            case kAudioDevicePropertyIsHidden: PUT(UInt32, isHidden(object));
            case kAudioDevicePropertyZeroTimeStampPeriod: PUT(UInt32, PERIOD);
            case kAudioDevicePropertyPreferredChannelsForStereo: *size = 2 * sizeof(UInt32); if (out) { if (capacity < *size) return kAudioHardwareBadPropertySizeError; ((UInt32 *)out)[0] = 1; ((UInt32 *)out)[1] = 2; } return 0;
            case kAudioDevicePropertyPreferredChannelLayout: PUT(AudioChannelLayout, ((AudioChannelLayout){ .mChannelLayoutTag = kAudioChannelLayoutTag_Stereo }));
            default: return kAudioHardwareUnknownPropertyError;
        }
    }
    if (isStream(object)) switch (address->mSelector) {
        case kAudioObjectPropertyBaseClass: PUT(AudioClassID, kAudioObjectClassID);
        case kAudioObjectPropertyClass: PUT(AudioClassID, kAudioStreamClassID);
        case kAudioObjectPropertyOwner: PUT(AudioObjectID, object - kStreamOffset);
        case kAudioObjectPropertyOwnedObjects: *size = 0; return 0;
        case kAudioStreamPropertyIsActive: PUT(UInt32, 1);
        case kAudioStreamPropertyDirection: PUT(UInt32, isInput(object - kStreamOffset));
        case kAudioStreamPropertyTerminalType: PUT(UInt32, isInput(object - kStreamOffset) ? kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeSpeaker);
        case kAudioStreamPropertyStartingChannel: PUT(UInt32, 1);
        case kAudioStreamPropertyLatency: PUT(UInt32, 0);
        case kAudioStreamPropertyVirtualFormat: case kAudioStreamPropertyPhysicalFormat: PUT(AudioStreamBasicDescription, format());
        case kAudioStreamPropertyAvailableVirtualFormats: case kAudioStreamPropertyAvailablePhysicalFormats: PUT(AudioStreamRangedDescription, ((AudioStreamRangedDescription){ format(), { RATE, RATE } }));
        default: return kAudioHardwareUnknownPropertyError;
    }
    return kAudioHardwareBadObjectError;
}

static HRESULT queryInterface(void *driver, REFIID uuid, LPVOID *out);
static ULONG addRef(void *driver) { return ++gRefs; }
static ULONG release(void *driver) { return gRefs > 1 ? --gRefs : 1; }
static OSStatus initialize(AudioServerPlugInDriverRef driver, AudioServerPlugInHostRef host) {
    gHost = host;
    mach_timebase_info_data_t base; mach_timebase_info(&base);
    gTicksPerPeriod = PERIOD / RATE * 1e9 * base.denom / base.numer;
    gAnchor = mach_absolute_time();
    return 0;
}
static OSStatus createDevice(AudioServerPlugInDriverRef d, CFDictionaryRef a, const AudioServerPlugInClientInfo *b, AudioObjectID *c) { return kAudioHardwareUnsupportedOperationError; }
static OSStatus destroyDevice(AudioServerPlugInDriverRef d, AudioObjectID a) { return kAudioHardwareUnsupportedOperationError; }
static OSStatus client(AudioServerPlugInDriverRef d, AudioObjectID device, const AudioServerPlugInClientInfo *info) { return isDevice(device) ? 0 : kAudioHardwareBadObjectError; }
static OSStatus configure(AudioServerPlugInDriverRef d, AudioObjectID device, UInt64 action, void *info) { return 0; }

static Boolean hasProperty(AudioServerPlugInDriverRef d, AudioObjectID object, pid_t pid, const AudioObjectPropertyAddress *address) { UInt32 size; return address && property(object, address, 0, NULL, 0, &size, NULL) == 0; }
static Boolean canSet(AudioObjectID object, AudioObjectPropertySelector selector) { return (isDevice(object) && selector == kAudioDevicePropertyNominalSampleRate) || (isStream(object) && (selector == kAudioStreamPropertyVirtualFormat || selector == kAudioStreamPropertyPhysicalFormat || selector == kAudioStreamPropertyIsActive)); }
static OSStatus isSettable(AudioServerPlugInDriverRef d, AudioObjectID object, pid_t pid, const AudioObjectPropertyAddress *address, Boolean *out) {
    if (!hasProperty(d, object, pid, address)) return kAudioHardwareUnknownPropertyError;
    *out = canSet(object, address->mSelector); return 0;
}
static OSStatus getSize(AudioServerPlugInDriverRef d, AudioObjectID object, pid_t pid, const AudioObjectPropertyAddress *address, UInt32 qs, const void *q, UInt32 *out) { return property(object, address, qs, q, 0, out, NULL); }
static OSStatus getData(AudioServerPlugInDriverRef d, AudioObjectID object, pid_t pid, const AudioObjectPropertyAddress *address, UInt32 qs, const void *q, UInt32 capacity, UInt32 *size, void *out) { return property(object, address, qs, q, capacity, size, out); }
static OSStatus setData(AudioServerPlugInDriverRef d, AudioObjectID object, pid_t pid, const AudioObjectPropertyAddress *address, UInt32 qs, const void *q, UInt32 size, const void *data) {
    // The format is fixed. Accept a request for what is already in use and refuse anything else.
    if (!canSet(object, address->mSelector)) return kAudioHardwareUnsupportedOperationError;
    if (address->mSelector == kAudioStreamPropertyIsActive) return 0;
    if (address->mSelector == kAudioDevicePropertyNominalSampleRate) return size == sizeof(Float64) && *(const Float64 *)data == RATE ? 0 : kAudioDeviceUnsupportedFormatError;
    const AudioStreamBasicDescription *wanted = data;
    return size == sizeof(*wanted) && wanted->mSampleRate == RATE && wanted->mFormatID == kAudioFormatLinearPCM && wanted->mChannelsPerFrame == CHANNELS && wanted->mBitsPerChannel == 32 ? 0 : kAudioDeviceUnsupportedFormatError;
}

static OSStatus startIO(AudioServerPlugInDriverRef d, AudioObjectID device, UInt32 c) { if (!isDevice(device)) return kAudioHardwareBadObjectError; pthread_mutex_lock(&gLock); gRunning[device]++; pthread_mutex_unlock(&gLock); return 0; }
static OSStatus stopIO(AudioServerPlugInDriverRef d, AudioObjectID device, UInt32 c) { if (!isDevice(device)) return kAudioHardwareBadObjectError; pthread_mutex_lock(&gLock); if (gRunning[device]) gRunning[device]--; pthread_mutex_unlock(&gLock); return 0; }
// Every device shares one clock, so a sample time means the same moment on both sides of a pair.
static OSStatus zeroTimeStamp(AudioServerPlugInDriverRef d, AudioObjectID device, UInt32 c, Float64 *sample, UInt64 *host, UInt64 *seed) {
    const UInt64 periods = (UInt64)((mach_absolute_time() - gAnchor) / gTicksPerPeriod);
    *sample = (Float64)periods * PERIOD; *host = gAnchor + (UInt64)(periods * gTicksPerPeriod); *seed = 1; return 0;
}
static OSStatus willDo(AudioServerPlugInDriverRef d, AudioObjectID device, UInt32 c, UInt32 operation, Boolean *will, Boolean *inPlace) {
    if (!isDevice(device)) return kAudioHardwareBadObjectError;
    *will = operation == (isInput(device) ? kAudioServerPlugInIOOperationReadInput : kAudioServerPlugInIOOperationWriteMix); *inPlace = true; return 0;
}
static OSStatus beginOrEnd(AudioServerPlugInDriverRef d, AudioObjectID device, UInt32 c, UInt32 o, UInt32 f, const AudioServerPlugInIOCycleInfo *i) { return 0; }
static OSStatus doIO(AudioServerPlugInDriverRef d, AudioObjectID device, AudioObjectID stream, UInt32 c, UInt32 operation, UInt32 frames, const AudioServerPlugInIOCycleInfo *cycle, void *main, void *secondary) {
    if (!isDevice(device) || !main) return kAudioHardwareBadObjectError;
    Ring *ring = ringFor(device); float *buffer = main;
    if (operation == kAudioServerPlugInIOOperationWriteMix) {
        const int64_t start = (int64_t)cycle->mOutputTime.mSampleTime, end = atomic_load(&ring->end);
        // Silence any gap so old audio is never replayed.
        if (start > end) for (int64_t i = start - end > RING_FRAMES ? start - RING_FRAMES : end; i < start; i++) memset(&ring->data[(i & (RING_FRAMES - 1)) * CHANNELS], 0, FRAME_BYTES);
        for (UInt32 i = 0; i < frames; i++) memcpy(&ring->data[((start + i) & (RING_FRAMES - 1)) * CHANNELS], &buffer[i * CHANNELS], FRAME_BYTES);
        if (start + frames > end) atomic_store(&ring->end, start + frames);
    } else if (operation == kAudioServerPlugInIOOperationReadInput) {
        const int64_t start = (int64_t)cycle->mInputTime.mSampleTime, end = atomic_load(&ring->end);
        for (UInt32 i = 0; i < frames; i++) {
            const int64_t at = start + i;
            if (at >= 0 && at < end && at >= end - RING_FRAMES) memcpy(&buffer[i * CHANNELS], &ring->data[(at & (RING_FRAMES - 1)) * CHANNELS], FRAME_BYTES);
            else memset(&buffer[i * CHANNELS], 0, FRAME_BYTES);
        }
    }
    return 0;
}

static AudioServerPlugInDriverInterface gInterface = {
    NULL, queryInterface, addRef, release, initialize, createDevice, destroyDevice, client, client, configure, configure,
    hasProperty, isSettable, getSize, getData, setData, startIO, stopIO, zeroTimeStamp, willDo, beginOrEnd, doIO, beginOrEnd,
};
static AudioServerPlugInDriverInterface *gInterfacePointer = &gInterface;
static AudioServerPlugInDriverRef gDriver = &gInterfacePointer;
static HRESULT queryInterface(void *driver, REFIID uuid, LPVOID *out) {
    CFUUIDRef wanted = CFUUIDCreateFromUUIDBytes(NULL, uuid);
    const Boolean known = CFEqual(wanted, IUnknownUUID) || CFEqual(wanted, kAudioServerPlugInDriverInterfaceUUID);
    CFRelease(wanted);
    if (!known) { *out = NULL; return E_NOINTERFACE; }
    addRef(driver); *out = gDriver; return 0;
}
__attribute__((visibility("default"))) void *TheaAudioCreate(CFAllocatorRef allocator, CFUUIDRef type) { return CFEqual(type, kAudioServerPlugInTypeUUID) ? gDriver : NULL; }
