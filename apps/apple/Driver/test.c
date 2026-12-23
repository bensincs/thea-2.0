// Loads the built driver the way coreaudiod does and exercises it, without installing anything.
#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define CHECK(X) do { if (!(X)) { printf("FAILED line %d: %s\n", __LINE__, #X); exit(1); } } while (0)
static AudioServerPlugInDriverRef d;
static AudioObjectPropertyAddress at(UInt32 selector, UInt32 scope) { return (AudioObjectPropertyAddress){ selector, scope, 0 }; }
static UInt32 number(AudioObjectID id, UInt32 selector, UInt32 scope) { AudioObjectPropertyAddress a = at(selector, scope); UInt32 v = 99, size = 0; CHECK((*d)->GetPropertyData(d, id, 0, &a, 0, NULL, 4, &size, &v) == 0 && size == 4); return v; }
static float io(AudioObjectID device, UInt32 operation, double when, float value) {
    float buffer[1024]; for (int i = 0; i < 1024; i++) buffer[i] = value; AudioServerPlugInIOCycleInfo cycle = {0}; cycle.mInputTime.mSampleTime = when; cycle.mOutputTime.mSampleTime = when;
    CHECK((*d)->DoIOOperation(d, device, device + 10, 1, operation, 512, &cycle, buffer, NULL) == 0); return buffer[700];
}
int main(int argc, char **argv) {
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (UInt8 *)argv[1], strlen(argv[1]), true);
    CFPlugInRef plugin = CFPlugInCreate(NULL, url); CHECK(plugin);
    CFArrayRef factories = CFPlugInFindFactoriesForPlugInTypeInPlugIn(kAudioServerPlugInTypeUUID, plugin); CHECK(factories && CFArrayGetCount(factories) == 1);
    IUnknownVTbl **unknown = CFPlugInInstanceCreate(NULL, CFArrayGetValueAtIndex(factories, 0), kAudioServerPlugInTypeUUID); CHECK(unknown);
    CHECK((*unknown)->QueryInterface(unknown, CFUUIDGetUUIDBytes(kAudioServerPlugInDriverInterfaceUUID), (LPVOID *)&d) == 0 && d);
    static const AudioServerPlugInHostInterface host = {0}; CHECK((*d)->Initialize(d, &host) == 0);
    AudioObjectPropertyAddress list = at(kAudioPlugInPropertyDeviceList, kAudioObjectPropertyScopeGlobal); UInt32 size; AudioObjectID ids[8];
    CHECK((*d)->GetPropertyDataSize(d, 1, 0, &list, 0, NULL, &size) == 0 && size == 16); CHECK((*d)->GetPropertyData(d, 1, 0, &list, 0, NULL, sizeof ids, &size, ids) == 0);
    const char *names[] = { "Thea Mic", "Thea Mic Feed", "Thea Speaker", "Thea Speaker Feed" };
    for (int i = 0; i < 4; i++) {
        AudioObjectPropertyAddress a = at(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal); CFStringRef s; CHECK((*d)->GetPropertyData(d, ids[i], 0, &a, 0, NULL, 8, &size, &s) == 0);
        char text[64]; CFStringGetCString(s, text, 64, kCFStringEncodingUTF8); CHECK(!strcmp(text, names[i]));
        CHECK(number(ids[i], kAudioDevicePropertyIsHidden, kAudioObjectPropertyScopeGlobal) == (UInt32)(i % 2));
        // Each device is one-directional, so Teams lists the mic only as a mic and the speaker only as a speaker.
        for (int input = 0; input < 2; input++) { a = at(kAudioDevicePropertyStreams, input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput); CHECK((*d)->GetPropertyDataSize(d, ids[i], 0, &a, 0, NULL, &size) == 0); CHECK((size == 4) == (input == (i == 0 || i == 3))); }
        a = at('zzzz', kAudioObjectPropertyScopeGlobal); CHECK(!(*d)->HasProperty(d, ids[i], 0, &a));
        a = at(kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal); double rate = 44100; CHECK((*d)->SetPropertyData(d, ids[i], 0, &a, 0, NULL, 8, &rate)); rate = 48000; CHECK(!(*d)->SetPropertyData(d, ids[i], 0, &a, 0, NULL, 8, &rate));
        Float64 sample; UInt64 host, seed; CHECK((*d)->GetZeroTimeStamp(d, ids[i], 1, &sample, &host, &seed) == 0 && fmod(sample, 16384) == 0);
    }
    const UInt32 write = kAudioServerPlugInIOOperationWriteMix, read = kAudioServerPlugInIOOperationReadInput;
    CHECK(io(ids[0], read, 1000, 9) == 0);                       // silent before anything is written
    io(ids[1], write, 1000, 0.5f); io(ids[2], write, 1000, 0.25f);
    CHECK(io(ids[0], read, 1000, 9) == 0.5f);                    // app -> Thea Mic
    CHECK(io(ids[3], read, 1000, 9) == 0.25f);                   // Thea Speaker -> app, and no crosstalk
    CHECK(io(ids[0], read, 1000, 9) == 0.5f);                    // several apps may record at once
    CHECK(io(ids[0], read, 1000 + 65536, 9) == 0);               // a stopped writer goes silent, never repeats
    io(ids[1], write, 9000, 0.5f); CHECK(io(ids[0], read, 5000, 9) == 0);  // gaps are silence
    printf("driver checks passed\n"); return 0;
}
