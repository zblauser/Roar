// roar-say: `say` for the Kokoro voices, on a Mac. get-voices.sh builds it.
//
//   roar-say -v heart [-r WORDS_A_MINUTE] [-b VOICE] -f TEXT_FILE -o OUT.aiff|OUT.m4a
//   roar-say -v heart [-r WORDS_A_MINUTE] --lines
//
// The second one makes a file for each line of its input, "<out> TAB <text>", for as long as that's
// open. A file is there once it's whole; an empty one with .no after its name says it didn't work.
//
// The voice takes two seconds to load and 700 MB, so it's loaded once for everybody who asks: the
// first one starts `roar-say --serve`, which makes one file after the other, and ends when
// nobody has asked for ten minutes. They meet at voice.sock in Roar's state folder. Someone is
// listening, so it goes before a build or a test run that wants every core, but not while you talk:
// then the speech recognition goes first.
//
// When the voice doesn't work, the first form has `say` make the file, with the system's voice or
// the one after -b, so a reading is never lost to that.
#include <AudioToolbox/AudioToolbox.h>
#include <errno.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <mach/mach.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include "sherpa-onnx/c-api/c-api.h"

#define IDLE 600     // seconds without anything to do until the server ends
#define NORMAL 190.0 // words a minute at the voice's own speed
#define GAIN 2.1f    // as loud as the system's voices
#define CLIENTS 16
#define AHEAD 6      // of 31, what programs in a terminal have; what you click on in an app has 46

static const struct { const char *name; int id; } VOICES[] = {{"heart", 3}, {"bella", 2}, {"michael", 16}, {"fenrir", 14}};

static int voice_id(const char *name) {
  for (size_t i = 0; i < sizeof VOICES / sizeof *VOICES; i++)
    if (!strcmp(name, VOICES[i].name)) return VOICES[i].id;
  return -1;
}

// This program's own path: the voice is beside its folder.
static char me[PATH_MAX];
static void find_me(void) {
  char path[PATH_MAX];
  uint32_t size = sizeof path;
  if (_NSGetExecutablePath(path, &size) || !realpath(path, me)) me[0] = 0;
}

// Sound files -----------------------------------------------------------------------

static int write_sound(const char *path, const float *samples, int n, int rate) {
  const char *dot = strrchr(path, '.');
  int aac = dot && !strcmp(dot, ".m4a");
  AudioStreamBasicDescription file = {.mSampleRate = rate, .mChannelsPerFrame = 1}, mine = {0};
  if (aac) {
    file.mFormatID = kAudioFormatMPEG4AAC;
  } else {
    file.mFormatID = kAudioFormatLinearPCM;
    file.mFormatFlags = kAudioFormatFlagIsBigEndian | kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked;
    file.mBitsPerChannel = 16;
    file.mBytesPerFrame = file.mBytesPerPacket = 2;
    file.mFramesPerPacket = 1;
  }
  mine.mSampleRate = rate;
  mine.mFormatID = kAudioFormatLinearPCM;
  mine.mFormatFlags = kAudioFormatFlagsNativeFloatPacked;
  mine.mChannelsPerFrame = mine.mFramesPerPacket = 1;
  mine.mBitsPerChannel = 32;
  mine.mBytesPerFrame = mine.mBytesPerPacket = 4;
  CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)path, (CFIndex)strlen(path), false);
  ExtAudioFileRef out = NULL;
  OSStatus err = ExtAudioFileCreateWithURL(url, aac ? kAudioFileM4AType : kAudioFileAIFFType, &file, NULL, kAudioFileFlags_EraseFile, &out);
  CFRelease(url);
  if (err) return -1;
  err = ExtAudioFileSetProperty(out, kExtAudioFileProperty_ClientDataFormat, sizeof mine, &mine);
  if (!err && aac) { // small enough for a phone on a weak signal
    AudioConverterRef to = NULL;
    UInt32 size = sizeof to, bits = 40000;
    CFArrayRef none = NULL;
    if (!ExtAudioFileGetProperty(out, kExtAudioFileProperty_AudioConverter, &size, &to) &&
        !AudioConverterSetProperty(to, kAudioConverterEncodeBitRate, sizeof bits, &bits))
      ExtAudioFileSetProperty(out, kExtAudioFileProperty_ConverterConfig, sizeof none, &none);
  }
  for (int at = 0; !err && at < n; at += 24000) {
    UInt32 some = (UInt32)(n - at < 24000 ? n - at : 24000);
    AudioBufferList list = {.mNumberBuffers = 1, .mBuffers = {{1, some * 4, (void *)(samples + at)}}};
    err = ExtAudioFileWrite(out, some, &list);
  }
  OSStatus end = ExtAudioFileDispose(out);
  return err || end ? -1 : 0;
}

// Louder, and what would be too loud then is bent, not cut off.
static float *louder(const float *in, int n) {
  float *out = malloc(sizeof(float) * (size_t)(n ? n : 1));
  for (int i = 0; out && i < n; i++) {
    float x = in[i] * GAIN, a = x < 0 ? -x : x;
    if (a > 0.7f) a = 0.7f + 0.27f * (1 - 1 / (1 + (a - 0.7f) / 0.27f));
    out[i] = x < 0 ? -a : a;
  }
  return out;
}

// The server ------------------------------------------------------------------------

static const SherpaOnnxOfflineTts *load(void) {
  char dir[PATH_MAX], path[5][PATH_MAX + 32];
  const char *files[5] = {"model.onnx", "voices.bin", "tokens.txt", "espeak-ng-data", "lexicon-us-en.txt"};
  strlcpy(dir, me, sizeof dir);
  for (int i = 0; i < 2; i++) *strrchr(dir, '/') = 0; // bin/roar-say
  for (int i = 0; i < 5; i++) {
    snprintf(path[i], sizeof path[i], "%s/voices/kokoro/%s", dir, files[i]);
    if (access(path[i], R_OK)) return NULL;
  }
  SherpaOnnxOfflineTtsConfig c;
  memset(&c, 0, sizeof c);
  c.model.kokoro.model = path[0];
  c.model.kokoro.voices = path[1];
  c.model.kokoro.tokens = path[2];
  c.model.kokoro.data_dir = path[3];
  c.model.kokoro.lexicon = path[4];
  c.model.kokoro.length_scale = 1;
  c.model.provider = "cpu";
  long cores = sysconf(_SC_NPROCESSORS_ONLN);
  c.model.num_threads = cores > 5 ? 4 : cores > 2 ? (int)cores - 1 : 1; // one is left for the rest
  c.max_num_sentences = 1;
  return SherpaOnnxCreateOfflineTts(&c);
}

static int gone(int fd) {
  char c;
  struct pollfd p = {fd, POLLIN, 0};
  return poll(&p, 1, 0) > 0 && recv(fd, &c, 1, MSG_PEEK) <= 0;
}
static int32_t go_on(const float *samples, int32_t n, float p, void *fd) {
  (void)samples, (void)n, (void)p;
  return !gone(*(int *)fd); // whoever wanted it may have ended, as when you skip
}

// One request, "<out> TAB <voice's number> TAB <speed> TAB <text>".
static int make(const SherpaOnnxOfflineTts *tts, char *line, int fd) {
  char *out = strsep(&line, "\t"), *id = strsep(&line, "\t"), *speed = strsep(&line, "\t"), part[PATH_MAX];
  if (!line) return -1;
  SherpaOnnxGenerationConfig how;
  memset(&how, 0, sizeof how);
  how.silence_scale = 0.2f;
  how.sid = atoi(id);
  how.speed = (float)atof(speed);
  const SherpaOnnxGeneratedAudio *a = SherpaOnnxOfflineTtsGenerateWithConfig(tts, line, &how, go_on, &fd);
  int failed = -1;
  if (a && a->n > 0 && !gone(fd)) {
    const char *dot = strrchr(out, '.');
    snprintf(part, sizeof part, "%s.part%s", out, dot ? dot : "");
    float *loud = louder(a->samples, a->n);
    failed = loud ? write_sound(part, loud, a->n, a->sample_rate) : -1;
    free(loud);
    if (failed || rename(part, out)) failed = -1, unlink(part);
  }
  if (a) SherpaOnnxDestroyOfflineTtsGeneratedAudio(a);
  return failed;
}

// Talk writes how it's going several times a second, until it's over.
static int talking(void) {
  struct stat s;
  return !stat("talk/status.json", &s) && time(NULL) - s.st_mtime < 3;
}

// Which programs it goes before: its threads get so much more than what's usual. macOS lowers one
// that works a lot, unless it's told not to, and three that wait for each other are as slow as the
// slowest. The engine starts threads of its own, so it's all there are.
static void matters(int much) {
  thread_act_array_t all;
  mach_msg_type_number_t n;
  if (task_threads(mach_task_self(), &all, &n)) return;
  thread_precedence_policy_data_t how = {much};
  thread_extended_policy_data_t shares = {much < 0};
  for (mach_msg_type_number_t i = 0; i < n; i++) {
    thread_policy_set(all[i], THREAD_EXTENDED_POLICY, (thread_policy_t)&shares, THREAD_EXTENDED_POLICY_COUNT);
    thread_policy_set(all[i], THREAD_PRECEDENCE_POLICY, (thread_policy_t)&how, THREAD_PRECEDENCE_POLICY_COUNT);
    mach_port_deallocate(mach_task_self(), all[i]);
  }
  vm_deallocate(mach_task_self(), (vm_address_t)all, n * sizeof *all);
}

static struct { int fd; char *text; size_t n; } clients[CLIENTS];

static void leave(int i) {
  close(clients[i].fd);
  free(clients[i].text);
  memset(&clients[i], 0, sizeof clients[i]);
  clients[i].fd = -1;
}

static int serve(void) {
  int lock = open("voice.lock", O_CREAT | O_RDWR | O_CLOEXEC, 0600);
  if (lock < 0 || flock(lock, LOCK_EX | LOCK_NB)) return 0; // there's one already
  struct sockaddr_un at = {.sun_family = AF_UNIX, .sun_path = "voice.sock"};
  int door = socket(AF_UNIX, SOCK_STREAM, 0);
  unlink(at.sun_path);
  umask(0077);
  if (door < 0 || bind(door, (struct sockaddr *)&at, sizeof at) || listen(door, CLIENTS)) return 1;
  matters(AHEAD);
  const SherpaOnnxOfflineTts *tts = load();
  if (!tts) return unlink(at.sun_path), 1;
  for (int i = 0; i < CLIENTS; i++) clients[i].fd = -1;
  time_t busy = time(NULL);
  int next = 0, idle = getenv("ROAR_SAY_IDLE") ? atoi(getenv("ROAR_SAY_IDLE")) : IDLE;
  while (time(NULL) - busy < idle) {
    struct pollfd p[CLIENTS + 1] = {{door, POLLIN, 0}};
    for (int i = 0; i < CLIENTS; i++) p[i + 1] = (struct pollfd){clients[i].fd, POLLIN, 0};
    int ready = 0; // is there a whole line to work on?
    for (int i = 0; i < CLIENTS; i++) ready |= clients[i].n && memchr(clients[i].text, '\n', clients[i].n) != NULL;
    if (poll(p, CLIENTS + 1, ready ? 0 : idle < 5 ? 500 : 5000) < 0 && errno != EINTR) break;
    if (p[0].revents) {
      int fd = accept(door, NULL, NULL), i = 0;
      while (i < CLIENTS && clients[i].fd >= 0) i++;
      if (fd >= 0 && i == CLIENTS) close(fd);
      else if (fd >= 0) clients[i].fd = fd;
    }
    for (int i = 0; i < CLIENTS; i++) {
      if (clients[i].fd < 0 || !p[i + 1].revents) continue;
      char some[65536];
      ssize_t n = read(clients[i].fd, some, sizeof some);
      char *all = n > 0 ? realloc(clients[i].text, clients[i].n + (size_t)n) : NULL;
      if (!all) { leave(i); continue; }
      memcpy(all + clients[i].n, some, (size_t)n);
      clients[i].text = all;
      clients[i].n += (size_t)n;
    }
    for (int k = 0; k < CLIENTS; k++) { // one line, of each in turn
      int i = (next + k) % CLIENTS;
      char *end = clients[i].n ? memchr(clients[i].text, '\n', clients[i].n) : NULL;
      if (!end) continue;
      *end = 0;
      matters(talking() ? -AHEAD : AHEAD);
      int failed = make(tts, clients[i].text, clients[i].fd);
      size_t used = (size_t)(end - clients[i].text) + 1;
      memmove(clients[i].text, end + 1, clients[i].n -= used);
      if (write(clients[i].fd, failed ? "no\n" : "ok\n", 3) != 3) leave(i);
      next = i + 1;
      busy = time(NULL);
      break;
    }
  }
  unlink(at.sun_path);
  return 0;
}

// Asking it -------------------------------------------------------------------------

static void start_server(void) {
  pid_t child = fork();
  if (child == 0) { // twice, so it's nobody's child and outlives whoever asked first
    setsid();
    if (fork()) _exit(0);
    int none = open("/dev/null", O_RDWR);
    for (int fd = 0; fd < 3; fd++) dup2(none, fd);
    for (int fd = 3; fd < 256; fd++) close(fd);
    execl(me, me, "--serve", (char *)NULL);
    _exit(1);
  }
  if (child > 0) waitpid(child, NULL, 0);
}

static int reach(void) {
  struct sockaddr_un at = {.sun_family = AF_UNIX, .sun_path = "voice.sock"};
  for (int i = 0; i < 100; i++) {
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd >= 0 && !connect(fd, (struct sockaddr *)&at, sizeof at)) return fd;
    if (fd >= 0) close(fd);
    if (i % 25 == 0) start_server(); // it may have ended just now
    usleep(40000);
  }
  return -1;
}

// Has one file made. `fd` is kept for the next.
static int ask(int *fd, const char *out, int voice, double speed, const char *text) {
  size_t size = strlen(out) + strlen(text) + 64;
  char *line = malloc(size);
  int n = snprintf(line, size, "%s\t%d\t%.3f\t", out, voice, speed), made = -1;
  for (const char *c = text; *c; c++) line[n++] = *c == '\n' || *c == '\t' || *c == '\r' ? ' ' : *c;
  line[n++] = '\n';
  for (int again = 0; again < 2; again++) { // it may end just when it's asked
    if (*fd < 0) *fd = reach();
    if (*fd < 0) break;
    int sent = 0;
    while (sent < n) {
      ssize_t some = write(*fd, line + sent, (size_t)(n - sent));
      if (some <= 0) break;
      sent += (int)some;
    }
    char answer[3];
    if (sent == n && recv(*fd, answer, 3, MSG_WAITALL) == 3) {
      made = answer[0] == 'o' ? 0 : -1;
      break;
    }
    close(*fd);
    *fd = -1;
  }
  free(line);
  return made;
}

static char *whole(const char *path) {
  FILE *f = fopen(path, "r");
  if (!f) return NULL;
  char *text = NULL;
  size_t size = 0;
  ssize_t n = getdelim(&text, &size, 0, f);
  fclose(f);
  if (n < 0) return free(text), NULL;
  return text;
}

int main(int argc, char **argv) {
  const char *voice = "heart", *rate = NULL, *file = NULL, *out = NULL, *instead = NULL;
  int lines = 0, server = 0, n;
  for (int i = 1; i < argc; i++) {
    const char *more = i + 1 < argc ? argv[i + 1] : NULL;
    if (!strcmp(argv[i], "--lines")) lines = 1;
    else if (!strcmp(argv[i], "--serve")) server = 1;
    else if (more && !strcmp(argv[i], "-v")) voice = argv[++i];
    else if (more && !strcmp(argv[i], "-r")) rate = argv[++i];
    else if (more && !strcmp(argv[i], "-b")) instead = argv[++i];
    else if (more && !strcmp(argv[i], "-f")) file = argv[++i];
    else if (more && !strcmp(argv[i], "-o")) out = argv[++i];
    else return fprintf(stderr, "roar-say: what is %s?\n", argv[i]), 2;
  }
  int id = voice_id(voice);
  if (id < 0 || (!server && !lines && !(file && out))) return fprintf(stderr, "roar-say -v heart|bella|michael|fenrir [-r RATE] [-b VOICE] -f FILE -o OUT\n"), 2;
  double speed = rate && atof(rate) > 0 ? atof(rate) / NORMAL : 1;
  signal(SIGPIPE, SIG_IGN);
  find_me();

  // Paths are looked up before going to the state folder. The name of a socket has to be short.
  char *text = file ? whole(file) : NULL, full[PATH_MAX], state[PATH_MAX];
  if (out && out[0] != '/' && getcwd(state, sizeof state)) snprintf(full, sizeof full, "%s/%s", state, out), out = full;
  const char *base = getenv("XDG_STATE_HOME");
  if (base && *base) snprintf(state, sizeof state, "%s/roar", base);
  else snprintf(state, sizeof state, "%s/.local/state/roar", getenv("HOME") ? getenv("HOME") : "");
  if (chdir(state)) return perror(state), 1;
  if (server) return serve();

  int fd = -1;
  if (lines) {
    char *line = NULL;
    size_t size = 0;
    ssize_t long_;
    while ((long_ = getline(&line, &size, stdin)) > 0) {
      if (line[long_ - 1] == '\n') line[long_ - 1] = 0;
      char *rest = line, *to = strsep(&rest, "\t");
      if (!rest || !ask(&fd, to, id, speed, rest)) continue;
      char no[PATH_MAX];
      snprintf(no, sizeof no, "%s.no", to);
      close(open(no, O_CREAT | O_WRONLY, 0600));
    }
    return 0;
  }
  if (!text) return fprintf(stderr, "can't read %s\n", file), 1;
  if (!ask(&fd, out, id, speed, text)) return 0;
  const char *dot = strrchr(out, '.'), *say[10] = {"say", "-f", file, "-o", out};
  n = 5;
  if (dot && !strcmp(dot, ".m4a")) say[n++] = "--data-format=aac";
  if (instead) say[n++] = "-v", say[n++] = instead;
  execv("/usr/bin/say", (char **)say);
  return 1;
}
