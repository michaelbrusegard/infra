// The macOS audio side of music_lighting_mac.py. `capture` writes what the
// given processes play, or all system output, as mono 32-bit float at 32 kHz
// to stdout; `processes` lists Core Audio's processes as JSON; `convert`
// feeds stdin through the same mixdown, resampler, output and shutdown, for
// the tests.
//
// It lives in an app bundle whose Info.plist explains the System Audio
// Recording prompt. Exit codes follow sysexits.h: 77 when that permission is
// denied, 75 when the output device, its streams, the format or permission
// changed and a new tap is needed, 66 when the processes are gone, 69 when
// Core Audio refuses.

#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#import <CoreAudio/CoreAudio.h>
#import <Foundation/Foundation.h>
#include <crt_externs.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdatomic.h>
#include <sys/wait.h>
#include <sysexits.h>
#include <unistd.h>

enum { RATE = 32000, RING = 1 << 14, BLOCK = 4096, OUT = 4 * BLOCK };
enum { GRANTED = 0, DENIED = 1, UNKNOWN = 2 };
static const OSStatus DRAINED = 'drnd';

// The IO block is the only writer and the drain thread the only reader, so
// two counters are all the locking needed. A full ring drops new audio rather
// than grow.
static float ring[RING];
static _Atomic uint64_t written, taken;
static _Atomic int result = -1;
static pid_t child, parent;

static void finish(int code) {
    int none = -1;
    atomic_compare_exchange_strong(&result, &none, code);
}

static void stop(int signal) { finish(EX_OK); }

static void relay(int signal) {
    if (child > 0) kill(child, signal);
}

// Without SA_RESTART, so a blocking read or poll returns to check for a stop.
static void handle(int signal, void (*handler)(int)) {
    struct sigaction action = {.sa_handler = handler};
    sigaction(signal, &action, NULL);
}

static bool stopping(void) { return atomic_load(&result) >= 0; }

// A stream switched off for this IO block arrives without data and is left
// out of the mixdown.
static void push(const AudioBufferList *list) {
    UInt32 channels = 0, frames = UINT32_MAX;
    for (UInt32 b = 0; b < list->mNumberBuffers; b++) {
        const AudioBuffer *buffer = &list->mBuffers[b];
        if (!buffer->mData || !buffer->mNumberChannels) continue;
        channels += buffer->mNumberChannels;
        frames = MIN(frames, buffer->mDataByteSize / (buffer->mNumberChannels * (UInt32)sizeof(float)));
    }
    if (!channels) return;
    uint64_t head = atomic_load_explicit(&written, memory_order_relaxed);
    uint64_t room = RING - (head - atomic_load_explicit(&taken, memory_order_acquire));
    frames = (UInt32)MIN((uint64_t)frames, room);
    for (UInt32 i = 0; i < frames; i++) {
        float sum = 0;
        for (UInt32 b = 0; b < list->mNumberBuffers; b++) {
            const AudioBuffer *buffer = &list->mBuffers[b];
            const float *data = buffer->mData;
            if (!data) continue;
            for (UInt32 c = 0; c < buffer->mNumberChannels; c++) sum += data[i * buffer->mNumberChannels + c];
        }
        ring[(head + i) % RING] = sum / channels;
    }
    atomic_store_explicit(&written, head + frames, memory_order_release);
}

static UInt32 pop(float *out, UInt32 most) {
    uint64_t tail = atomic_load_explicit(&taken, memory_order_relaxed);
    uint64_t waiting = atomic_load_explicit(&written, memory_order_acquire) - tail;
    UInt32 count = (UInt32)MIN(waiting, (uint64_t)most);
    for (UInt32 i = 0; i < count; i++) out[i] = ring[(tail + i) % RING];
    atomic_store_explicit(&taken, tail + count, memory_order_release);
    return count;
}

static AudioStreamBasicDescription mono(Float64 rate) {
    return (AudioStreamBasicDescription){
        .mSampleRate = rate,
        .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
        .mBytesPerPacket = sizeof(float),
        .mFramesPerPacket = 1,
        .mBytesPerFrame = sizeof(float),
        .mChannelsPerFrame = 1,
        .mBitsPerChannel = 32,
    };
}

static AudioConverterRef resampler(Float64 rate) {
    AudioStreamBasicDescription in = mono(rate), out = mono(RATE);
    AudioConverterRef converter = NULL;
    if (AudioConverterNew(&in, &out, &converter)) return NULL;
    UInt32 quality = kAudioConverterQuality_High;
    AudioConverterSetProperty(converter, kAudioConverterSampleRateConverterQuality, sizeof quality, &quality);
    return converter;
}

typedef struct {
    const float *data;
    UInt32 count;
} Pending;

static OSStatus supply(AudioConverterRef converter, UInt32 *packets, AudioBufferList *list,
                       AudioStreamPacketDescription **descriptions, void *context) {
    Pending *pending = context;
    UInt32 count = MIN(*packets, pending->count);
    *packets = count;
    if (!count) return DRAINED;
    list->mBuffers[0] = (AudioBuffer){1, count * (UInt32)sizeof(float), (void *)pending->data};
    pending->data += count;
    pending->count -= count;
    return noErr;
}

// Stdout does not block, so a reader that stops reading holds up neither
// shutdown nor the tap; a reader that has gone ends the stream.
static bool emit(const float *samples, UInt32 count) {
    const char *bytes = (const char *)samples;
    size_t left = count * sizeof(float);
    while (left && !stopping()) {
        ssize_t sent = write(STDOUT_FILENO, bytes, left);
        if (sent > 0) {
            bytes += sent;
            left -= (size_t)sent;
        } else if (sent < 0 && (errno == EAGAIN || errno == EINTR)) {
            struct pollfd out = {STDOUT_FILENO, POLLOUT, 0};
            poll(&out, 1, 100);
        } else {
            finish(EX_OK);
        }
    }
    return !left;
}

static bool convert(AudioConverterRef converter, const float *samples, UInt32 count) {
    static float out[OUT];
    Pending pending = {samples, count};
    for (;;) {
        UInt32 frames = OUT;
        AudioBufferList list = {1, {{1, sizeof out, out}}};
        OSStatus status = AudioConverterFillComplexBuffer(converter, supply, &pending, &frames, &list, NULL);
        if (frames && !emit(out, frames)) return false;
        if (status == DRAINED) return true;
        if (status) return false;
    }
}

static void *drain(void *converter) {
    static float chunk[BLOCK];
    while (!stopping()) {
        UInt32 count = pop(chunk, BLOCK);
        if (!count) usleep(5000);
        else if (!convert(converter, chunk, count)) finish(EX_SOFTWARE);
    }
    return NULL;
}

static int fail(const char *what, OSStatus status) {
    fprintf(stderr, "%s failed (OSStatus %d)\n", what, (int)status);
    return EX_UNAVAILABLE;
}

static AudioObjectPropertyAddress global(AudioObjectPropertySelector selector) {
    return (AudioObjectPropertyAddress){selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
}

static AudioObjectPropertyAddress inputs(AudioObjectPropertySelector selector) {
    return (AudioObjectPropertyAddress){selector, kAudioObjectPropertyScopeInput, kAudioObjectPropertyElementMain};
}

static OSStatus get(AudioObjectID object, AudioObjectPropertySelector selector, UInt32 size, void *value) {
    AudioObjectPropertyAddress address = global(selector);
    return AudioObjectGetPropertyData(object, &address, 0, NULL, &size, value);
}

static OSStatus changed(AudioObjectID object, UInt32 count, const AudioObjectPropertyAddress *addresses, void *context) {
    finish(EX_TEMPFAIL);
    return noErr;
}

// TCC has no public call that reads this permission; without one, a denied
// tap is indistinguishable from silence. Absent the private one, -1.
static int permission(void) {
    static int (*preflight)(CFStringRef, CFDictionaryRef);
    if (!preflight) {
        void *tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY);
        preflight = tcc ? dlsym(tcc, "TCCAccessPreflight") : NULL;
    }
    return preflight ? preflight(CFSTR("kTCCServiceAudioCapture"), NULL) : -1;
}

static int stream(AudioObjectID device, AudioObjectID output, AudioObjectID tap, int access) {
    AudioStreamBasicDescription format;
    Float64 rate = 0;
    OSStatus status = get(tap, kAudioTapPropertyFormat, sizeof format, &format);
    if (status) return fail("reading the tap format", status);
    if (format.mFormatID != kAudioFormatLinearPCM || !(format.mFormatFlags & kAudioFormatFlagIsFloat) ||
        format.mBitsPerChannel != 32)
        return fail("reading a float tap format", kAudioDeviceUnsupportedFormatError);
    status = get(device, kAudioDevicePropertyNominalSampleRate, sizeof rate, &rate);
    if (status || rate <= 0) return fail("reading the sample rate", status);
    AudioConverterRef converter = resampler(rate);
    if (!converter) return fail("making the resampler", kAudio_ParamError);

    AudioObjectID watched[] = {kAudioObjectSystemObject, device, output, output, tap};
    AudioObjectPropertyAddress changes[] = {
        global(kAudioHardwarePropertyDefaultOutputDevice), global(kAudioDevicePropertyNominalSampleRate),
        global(kAudioDevicePropertyDeviceIsAlive), inputs(kAudioDevicePropertyStreams),
        global(kAudioTapPropertyFormat)};
    enum { WATCHED = sizeof watched / sizeof *watched };
    for (int i = 0; i < WATCHED; i++) AudioObjectAddPropertyListener(watched[i], &changes[i], changed, NULL);

    pthread_t thread;
    pthread_create(&thread, NULL, drain, converter);
    AudioDeviceIOProcID proc = NULL;
    status = AudioDeviceCreateIOProcIDWithBlock(
        &proc, device, NULL,
        ^(const AudioTimeStamp *now, const AudioBufferList *input, const AudioTimeStamp *inputTime,
          AudioBufferList *playback, const AudioTimeStamp *playbackTime) {
          push(input);
        });
    if (status) finish(fail("adding the IO block", status));
    else if ((status = AudioDeviceStart(device, proc))) finish(fail("starting the tap", status));

    for (int tick = 0; !stopping(); tick++) {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.1, false);
        if (getppid() != parent) finish(EX_OK);
        if (access == UNKNOWN && tick % 10 == 9) {
            int now = permission();
            if (now == GRANTED) finish(EX_TEMPFAIL);
            if (now == DENIED) finish(EX_NOPERM);
        }
    }

    if (proc) {
        AudioDeviceStop(device, proc);
        AudioDeviceDestroyIOProcID(device, proc);
    }
    pthread_join(thread, NULL);
    for (int i = 0; i < WATCHED; i++) AudioObjectRemovePropertyListener(watched[i], &changes[i], changed, NULL);
    AudioConverterDispose(converter);
    return atomic_load(&result);
}

// The output device clocks the aggregate, as in Apple's sample, but every
// stream a sub-device brings reaches the IO block as input. A device that
// records too, like a headset, would bring its microphone, so one with any
// input streams, or whose streams cannot be read, stays out and the tap
// alone makes up the aggregate. Without kAudioAggregateDeviceTapAutoStartKey,
// AudioDeviceStart does not wait for the tap's first audio, so a stop is never
// held up behind it.
static NSDictionary *composition(NSString *output, bool tapOnly, NSString *tap) {
    NSMutableDictionary *description = [@{
        @kAudioAggregateDeviceNameKey : @"Music Lighting",
        @kAudioAggregateDeviceUIDKey : NSUUID.UUID.UUIDString,
        @kAudioAggregateDeviceIsPrivateKey : @YES,
        @kAudioAggregateDeviceIsStackedKey : @NO,
        @kAudioAggregateDeviceSubDeviceListKey : tapOnly ? @[] : @[ @{@kAudioSubDeviceUIDKey : output} ],
        @kAudioAggregateDeviceTapListKey : @[ @{@kAudioSubTapDriftCompensationKey : @(!tapOnly), @kAudioSubTapUIDKey : tap} ],
    } mutableCopy];
    if (!tapOnly) description[@kAudioAggregateDeviceMainSubDeviceKey] = output;
    return description;
}

static bool records(AudioObjectID device) {
    AudioObjectPropertyAddress address = inputs(kAudioDevicePropertyStreams);
    UInt32 size = 0;
    return AudioObjectGetPropertyDataSize(device, &address, 0, NULL, &size) || size;
}

static int aggregate(AudioObjectID tap, NSString *tapUID, int access) {
    AudioObjectID output = kAudioObjectUnknown;
    CFStringRef outputUID = NULL;
    OSStatus status = get(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice, sizeof output, &output);
    if (!status) status = get(output, kAudioDevicePropertyDeviceUID, sizeof outputUID, &outputUID);
    if (status || !outputUID) return fail("finding the output device", status);
    NSDictionary *description = composition((__bridge_transfer NSString *)outputUID, records(output), tapUID);
    AudioObjectID device = kAudioObjectUnknown;
    status = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)description, &device);
    if (status) return fail("making the aggregate device", status);
    int code = stream(device, output, tap, access);
    AudioHardwareDestroyAggregateDevice(device);
    return code;
}

static int capture(int count, char **pids) {
    int access = permission();
    if (access == DENIED) {
        fputs("System Audio Recording is not allowed\n", stderr);
        return EX_NOPERM;
    }
    NSMutableArray<NSNumber *> *processes = [NSMutableArray array];
    for (int i = 0; i < count; i++) {
        char *end;
        long value = strtol(pids[i], &end, 10);
        if (*end || value <= 0 || value > INT32_MAX) return EX_USAGE;
        pid_t pid = (pid_t)value;
        AudioObjectID process = kAudioObjectUnknown;
        UInt32 size = sizeof process;
        AudioObjectPropertyAddress address = global(kAudioHardwarePropertyTranslatePIDToProcessObject);
        if (!AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, sizeof pid, &pid, &size, &process) &&
            process != kAudioObjectUnknown)
            [processes addObject:@(process)];
    }
    if (count && !processes.count) return EX_NOINPUT;
    CATapDescription *description = count ? [[CATapDescription alloc] initMonoMixdownOfProcesses:processes]
                                          : [[CATapDescription alloc] initMonoGlobalTapButExcludeProcesses:@[]];
    description.name = @"Music Lighting";
    description.privateTap = YES;
    description.muteBehavior = CATapUnmuted;
    AudioObjectID tap = kAudioObjectUnknown;
    OSStatus status = AudioHardwareCreateProcessTap(description, &tap);
    if (status) return fail("making the process tap", status);
    int code = aggregate(tap, description.UUID.UUIDString, access);
    AudioHardwareDestroyProcessTap(tap);
    return code;
}

// Run from a terminal, TCC would ask on behalf of the terminal and file the
// answer under it. Disclaiming responsibility, as Chromium and LLDB do, makes
// this bundle the one asked. It is private API; without it, the terminal is.
static void disclaim(char **argv) {
    if (getenv("MUSIC_LIGHTING_TAP_DISCLAIMED")) return;
    int (*set)(posix_spawnattr_t *, int) = dlsym(RTLD_DEFAULT, "responsibility_spawnattrs_setdisclaim");
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (!set || proc_pidpath(getpid(), path, sizeof path) <= 0) return;
    posix_spawnattr_t attributes;
    posix_spawnattr_init(&attributes);
    set(&attributes, 1);
    setenv("MUSIC_LIGHTING_TAP_DISCLAIMED", "1", 1);
    handle(SIGTERM, relay);
    handle(SIGINT, relay);
    handle(SIGHUP, relay);
    int error = posix_spawn(&child, path, NULL, &attributes, argv, *_NSGetEnviron());
    posix_spawnattr_destroy(&attributes);
    if (error) {
        unsetenv("MUSIC_LIGHTING_TAP_DISCLAIMED");
        return;
    }
    int status = 0;
    while (waitpid(child, &status, 0) < 0 && errno == EINTR) {
    }
    exit(WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status));
}

static NSArray<NSNumber *> *lineage(pid_t pid) {
    NSMutableArray<NSNumber *> *chain = [NSMutableArray array];
    while (pid > 1 && chain.count < 32) {
        [chain addObject:@(pid)];
        struct proc_bsdshortinfo info;
        if (proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, sizeof info) != sizeof info) break;
        pid = (pid_t)info.pbsi_ppid;
    }
    return chain;
}

static int list(void) {
    AudioObjectPropertyAddress address = global(kAudioHardwarePropertyProcessObjectList);
    UInt32 size = 0;
    OSStatus status = AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &address, 0, NULL, &size);
    NSMutableData *objects = [NSMutableData dataWithLength:size];
    if (!status) status = AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size, objects.mutableBytes);
    if (status) return fail("listing the audio processes", status);
    NSMutableArray *out = [NSMutableArray array];
    const AudioObjectID *ids = objects.bytes;
    for (UInt32 i = 0; i < size / sizeof(AudioObjectID); i++) {
        pid_t pid = -1;
        CFStringRef bundle = NULL;
        UInt32 playing = 0;
        if (get(ids[i], kAudioProcessPropertyPID, sizeof pid, &pid) || pid <= 0) continue;
        get(ids[i], kAudioProcessPropertyBundleID, sizeof bundle, &bundle);
        get(ids[i], kAudioProcessPropertyIsRunningOutput, sizeof playing, &playing);
        [out addObject:@{
            @"pid" : @(pid),
            @"bundle" : bundle ? (__bridge_transfer NSString *)bundle : @"",
            @"output" : playing ? @YES : @NO,
            @"lineage" : lineage(pid),
        }];
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:out options:0 error:NULL];
    fwrite(json.bytes, 1, json.length, stdout);
    fputc('\n', stdout);
    return EX_OK;
}

static int resample(const char *rateText, const char *channelsText) {
    Float64 rate = atof(rateText);
    int channels = atoi(channelsText);
    if (rate < 8000 || rate > 384000 || channels < 1 || channels > 16) return EX_USAGE;
    AudioConverterRef converter = resampler(rate);
    if (!converter) return EX_SOFTWARE;
    enum { FRAMES = 512 };
    float *block = calloc(FRAMES * channels, sizeof(float));
    static float chunk[BLOCK];
    size_t frames;
    while (!stopping() && (frames = fread(block, sizeof(float) * channels, FRAMES, stdin))) {
        if (getppid() != parent) finish(EX_OK);
        AudioBufferList list = {1, {{(UInt32)channels, (UInt32)(frames * channels * sizeof(float)), block}}};
        push(&list);
        UInt32 count;
        while ((count = pop(chunk, BLOCK)))
            if (!convert(converter, chunk, count)) finish(EX_SOFTWARE);
    }
    free(block);
    AudioConverterDispose(converter);
    finish(EX_OK);
    return atomic_load(&result);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        if (argc == 2 && !strcmp(argv[1], "processes")) return list();
        bool capturing = argc >= 2 && !strcmp(argv[1], "capture");
        if (!capturing && !(argc == 4 && !strcmp(argv[1], "convert"))) {
            fputs("usage: music-lighting-tap processes | capture [PID...] | convert RATE CHANNELS\n", stderr);
            return EX_USAGE;
        }
        disclaim(argv);
        parent = getppid();
        handle(SIGTERM, stop);
        handle(SIGINT, stop);
        handle(SIGHUP, stop);
        fcntl(STDOUT_FILENO, F_SETFL, fcntl(STDOUT_FILENO, F_GETFL) | O_NONBLOCK);
        return capturing ? capture(argc - 2, argv + 2) : resample(argv[2], argv[3]);
    }
}
