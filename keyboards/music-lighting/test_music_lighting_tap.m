// What music_lighting_tap.m decides without Core Audio running: which streams
// make up the aggregate device, and how the IO block mixes what it is handed.

#define main tap_main
#include "music_lighting_tap.m"
#undef main

static int failures;

static void check(bool ok, const char *what) {
    if (!ok) {
        fprintf(stderr, "FAIL: %s\n", what);
        failures++;
    }
}

static void compositions(void) {
    NSDictionary *speakers = composition(@"out", false, @"tap");
    check([speakers[@kAudioAggregateDeviceMainSubDeviceKey] isEqual:@"out"], "an output-only device clocks the aggregate");
    check([speakers[@kAudioAggregateDeviceSubDeviceListKey] isEqual:@[ @{@kAudioSubDeviceUIDKey : @"out"} ]],
          "an output-only device is its one sub-device");

    NSDictionary *headset = composition(@"out", true, @"tap");
    check(!headset[@kAudioAggregateDeviceMainSubDeviceKey], "a device that records does not clock the aggregate");
    check([headset[@kAudioAggregateDeviceSubDeviceListKey] count] == 0, "a device that records brings no streams");
    check([headset[@kAudioAggregateDeviceTapListKey] isEqual:@[
              @{@kAudioSubTapDriftCompensationKey : @NO, @kAudioSubTapUIDKey : @"tap"}
          ]],
          "the tap alone makes up the aggregate");
    check([headset[@kAudioAggregateDeviceIsPrivateKey] isEqual:@YES], "the aggregate is private");
}

static void mixdown(void) {
    float tap[] = {1, 3, -2, -4};
    struct {
        UInt32 count;
        AudioBuffer buffers[2];
    } layout = {2, {{1, 2 * sizeof(float), NULL}, {2, sizeof tap, tap}}};
    push((AudioBufferList *)&layout);
    float out[8];
    UInt32 count = pop(out, 8);
    check(count == 2, "a stream switched off leaves the others' frames");
    check(count == 2 && out[0] == 2 && out[1] == -3, "only streams with data are mixed");
}

int main(void) {
    @autoreleasepool {
        compositions();
        mixdown();
    }
    if (!failures) puts("ok");
    return failures ? 1 : 0;
}
