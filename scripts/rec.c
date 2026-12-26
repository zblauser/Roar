// rex-voice-rec: records a Mac's microphone into a WAV file, for rex-voice's
// Talk. scripts/get-whisper.sh builds it, and it needs nothing but macOS.
//
//   rex-voice-rec FILE SECONDS [MICROPHONE]
//       Record until SIGINT, until SECONDS pass, or until the program that
//       started this is gone. MICROPHONE is a name or the start of one; without
//       it, the system's input.
//   rex-voice-rec --list
//       Print the microphones' names, one per line.
//
// The file is 16 kHz mono 16-bit PCM, which is what whisper.cpp reads; macOS
// converts from whatever the microphone gives. (ffmpeg can record a Mac's
// microphone too, but now and then what it writes is noise.)

#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { RATE = 16000, BUFFERS = 4, BUFFER_BYTES = RATE / 20 * 2 }; // 50 ms each

static volatile sig_atomic_t stopping;
static FILE *out;
static UInt32 written;

static void on_signal(int sig) {
  (void)sig;
  stopping = 1;
}

// The WAV file -----------------------------------------------------------------

static void le(UInt32 value, int bytes) {
  for (int i = 0; i < bytes; i++) fputc((int)(value >> (8 * i) & 255), out);
}

static void write_header(UInt32 data_bytes) {
  fseek(out, 0, SEEK_SET);
  fputs("RIFF", out);
  le(36 + data_bytes, 4);
  fputs("WAVEfmt ", out);
  le(16, 4);        // size of this chunk
  le(1, 2);         // PCM
  le(1, 2);         // channels
  le(RATE, 4);      // samples a second
  le(RATE * 2, 4);  // bytes a second
  le(2, 2);         // bytes a frame
  le(16, 2);        // bits a sample
  fputs("data", out);
  le(data_bytes, 4);
  fflush(out);
}

// Microphones --------------------------------------------------------------------

static OSStatus get(AudioObjectID id, AudioObjectPropertySelector what,
                    AudioObjectPropertyScope scope, void *value, UInt32 *size) {
  AudioObjectPropertyAddress a = { what, scope, 0 };
  return AudioObjectGetPropertyData(id, &a, 0, NULL, size, value);
}

static CFStringRef text_of(AudioObjectID id, AudioObjectPropertySelector what) {
  CFStringRef s = NULL;
  UInt32 size = sizeof s;
  return get(id, what, kAudioObjectPropertyScopeGlobal, &s, &size) == noErr ? s : NULL;
}

static int records(AudioObjectID id) {
  AudioObjectPropertyAddress a = { kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeInput, 0 };
  UInt32 size = 0, channels = 0;
  if (AudioObjectGetPropertyDataSize(id, &a, 0, NULL, &size) != noErr || size == 0) return 0;
  AudioBufferList *list = malloc(size);
  if (list && AudioObjectGetPropertyData(id, &a, 0, NULL, &size, list) == noErr)
    for (UInt32 i = 0; i < list->mNumberBuffers; i++) channels += list->mBuffers[i].mNumberChannels;
  free(list);
  return channels > 0;
}

// The UID of the microphone called `name`, or whose name starts with it. With
// no name, prints them all instead.
static CFStringRef microphone(const char *name) {
  AudioObjectPropertyAddress a = { kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, 0 };
  UInt32 size = 0;
  CFStringRef found = NULL;
  if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &a, 0, NULL, &size) != noErr) return NULL;
  AudioObjectID *ids = malloc(size);
  if (!ids || AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &size, ids) != noErr) size = 0;
  for (UInt32 i = 0; i < size / sizeof *ids; i++) {
    char buf[512] = "";
    CFStringRef s = records(ids[i]) ? text_of(ids[i], kAudioObjectPropertyName) : NULL;
    if (!s || !CFStringGetCString(s, buf, sizeof buf, kCFStringEncodingUTF8)) continue;
    if (!name) {
      puts(buf);
    } else if (strcmp(buf, name) == 0) {
      found = text_of(ids[i], kAudioDevicePropertyDeviceUID);
      break;
    } else if (!found && strncmp(buf, name, strlen(name)) == 0) {
      found = text_of(ids[i], kAudioDevicePropertyDeviceUID);
    }
  }
  free(ids);
  return found;
}

// Recording ------------------------------------------------------------------------

static void on_audio(void *user, AudioQueueRef queue, AudioQueueBufferRef buffer, const AudioTimeStamp *at,
                     UInt32 packets, const AudioStreamPacketDescription *descriptions) {
  (void)user, (void)at, (void)packets, (void)descriptions;
  written += (UInt32)fwrite(buffer->mAudioData, 1, buffer->mAudioDataByteSize, out);
  fflush(out); // rex-voice watches the file grow
  if (!stopping) AudioQueueEnqueueBuffer(queue, buffer, 0, NULL);
}

static int fail(const char *what, OSStatus err) {
  fprintf(stderr, "%s (error %d)\n", what, (int)err);
  return 1;
}

int main(int argc, char **argv) {
  pid_t parent = getppid();
  if (argc == 2 && strcmp(argv[1], "--list") == 0) {
    microphone(NULL);
    return 0;
  }
  if (argc < 3) {
    fprintf(stderr, "usage: rex-voice-rec FILE SECONDS [MICROPHONE] | --list\n");
    return 2;
  }
  AudioStreamBasicDescription pcm = {
    .mSampleRate = RATE,
    .mFormatID = kAudioFormatLinearPCM,
    .mFormatFlags = kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
    .mBytesPerPacket = 2,
    .mFramesPerPacket = 1,
    .mBytesPerFrame = 2,
    .mChannelsPerFrame = 1,
    .mBitsPerChannel = 16,
  };
  AudioQueueRef queue = NULL;
  OSStatus err = AudioQueueNewInput(&pcm, on_audio, NULL, NULL, NULL, 0, &queue);
  if (err != noErr) return fail("couldn't open the audio system", err);
  if (argc > 3) {
    CFStringRef uid = microphone(argv[3]);
    if (!uid) {
      fprintf(stderr, "no microphone named %s\n", argv[3]);
      return 1;
    }
    err = AudioQueueSetProperty(queue, kAudioQueueProperty_CurrentDevice, &uid, sizeof uid);
    if (err != noErr) return fail("couldn't use that microphone", err);
  }
  out = fopen(argv[1], "wb");
  if (!out) {
    perror(argv[1]);
    return 1;
  }
  write_header(0);
  signal(SIGINT, on_signal);
  signal(SIGTERM, on_signal);
  for (int i = 0; i < BUFFERS; i++) {
    AudioQueueBufferRef buffer;
    err = AudioQueueAllocateBuffer(queue, BUFFER_BYTES, &buffer);
    if (err == noErr) err = AudioQueueEnqueueBuffer(queue, buffer, 0, NULL);
    if (err != noErr) return fail("couldn't set up the recording", err);
  }
  err = AudioQueueStart(queue, NULL);
  if (err != noErr) return fail("couldn't start the microphone", err);
  for (double left = atof(argv[2]); !stopping && left > 0 && getppid() == parent; left -= 0.02) usleep(20000);
  stopping = 1;
  AudioQueueStop(queue, true); // hands over what's left in the buffers
  AudioQueueDispose(queue, true);
  write_header(written);
  fclose(out);
  return 0;
}
