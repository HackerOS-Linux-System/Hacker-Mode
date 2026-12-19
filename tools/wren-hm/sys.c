#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>

#include "sys.h"
#include "wren.h"

static void abortWith(WrenVM* vm, const char* message)
{
  wrenSetSlotString(vm, 0, message);
  wrenAbortFiber(vm, 0);
}

void sysGetenv(WrenVM* vm)
{
  const char* value = getenv(wrenGetSlotString(vm, 1));
  if (value == NULL) wrenSetSlotNull(vm, 0);
  else wrenSetSlotString(vm, 0, value);
}

void sysSetenv(WrenVM* vm)
{
  if (setenv(wrenGetSlotString(vm, 1), wrenGetSlotString(vm, 2), 1) != 0)
    abortWith(vm, "setenv nie powiodło się");
}

void sysUnsetenv(WrenVM* vm)
{
  unsetenv(wrenGetSlotString(vm, 1));
}

void sysMkdtemp(WrenVM* vm)
{
  char* tmpl = strdup(wrenGetSlotString(vm, 1));
  if (tmpl == NULL || mkdtemp(tmpl) == NULL)
  {
    free(tmpl);
    abortWith(vm, "mkdtemp nie powiodło się");
    return;
  }
  wrenSetSlotString(vm, 0, tmpl);
  free(tmpl);
}

void sysChmod(WrenVM* vm)
{
  if (chmod(wrenGetSlotString(vm, 1), (mode_t)wrenGetSlotDouble(vm, 2)) != 0)
    abortWith(vm, "chmod nie powiodło się");
}

void sysFileMode(WrenVM* vm)
{
  struct stat st;
  if (stat(wrenGetSlotString(vm, 1), &st) != 0) wrenSetSlotDouble(vm, 0, -1);
  else wrenSetSlotDouble(vm, 0, (double)(st.st_mode & 07777));
}

void sysIsExecutable(WrenVM* vm)
{
  const char* path = wrenGetSlotString(vm, 1);
  struct stat st;
  wrenSetSlotBool(vm, 0, access(path, X_OK) == 0 &&
                         stat(path, &st) == 0 && S_ISREG(st.st_mode));
}

static double nowMonotonic(void)
{
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return ts.tv_sec + ts.tv_nsec / 1e9;
}

void sysRun(WrenVM* vm)
{
  // slot 1: argv (lista), 2: timeout, 3: capture, 4: quietErr
  wrenEnsureSlots(vm, 6);
  int argc = wrenGetListCount(vm, 1);
  if (argc < 1) { abortWith(vm, "argv jest puste"); return; }

  char** argv = calloc((size_t)argc + 1, sizeof(char*));
  for (int i = 0; i < argc; i++)
  {
    wrenGetListElement(vm, 1, i, 5);
    argv[i] = strdup(wrenGetSlotString(vm, 5));
  }

  double timeout = wrenGetSlotDouble(vm, 2);
  bool capture = wrenGetSlotBool(vm, 3);
  bool quietErr = wrenGetSlotBool(vm, 4);

  int pipefd[2] = { -1, -1 };
  if (capture && pipe(pipefd) != 0)
  {
    abortWith(vm, "pipe nie powiodło się");
    return;
  }

  fflush(NULL);
  pid_t pid = fork();
  if (pid < 0) { abortWith(vm, "fork nie powiodło się"); return; }

  if (pid == 0)
  {
    setpgid(0, 0);
    if (capture)
    {
      dup2(pipefd[1], STDOUT_FILENO);
      close(pipefd[0]);
      close(pipefd[1]);
    }
    if (quietErr)
    {
      int devnull = open("/dev/null", O_WRONLY);
      if (devnull >= 0) { dup2(devnull, STDERR_FILENO); close(devnull); }
    }
    execvp(argv[0], argv);
    _exit(127);
  }

  setpgid(pid, pid);
  if (capture)
  {
    close(pipefd[1]);
    fcntl(pipefd[0], F_SETFL, fcntl(pipefd[0], F_GETFL) | O_NONBLOCK);
  }

  size_t cap = 4096, len = 0;
  char* out = malloc(cap);
  double start = nowMonotonic();
  bool timedOut = false;
  int status = 0;

  for (;;)
  {
    if (capture)
    {
      struct pollfd pfd = { pipefd[0], POLLIN, 0 };
      poll(&pfd, 1, 50);
      char buf[4096];
      ssize_t n;
      while ((n = read(pipefd[0], buf, sizeof buf)) > 0)
      {
        if (len + (size_t)n > cap)
        {
          while (len + (size_t)n > cap) cap *= 2;
          out = realloc(out, cap);
        }
        memcpy(out + len, buf, (size_t)n);
        len += (size_t)n;
      }
    }
    else
    {
      usleep(50 * 1000);
    }

    pid_t r = waitpid(pid, &status, WNOHANG);
    if (r == pid) break;

    if (timeout > 0 && !timedOut && nowMonotonic() - start > timeout)
    {
      timedOut = true;
      killpg(pid, SIGTERM);
      // Daj procesom chwilę na posprzątanie, potem dobij.
      for (int i = 0; i < 40; i++)
      {
        usleep(50 * 1000);
        if (waitpid(pid, &status, WNOHANG) == pid) { r = pid; break; }
      }
      if (r != pid)
      {
        killpg(pid, SIGKILL);
        waitpid(pid, &status, 0);
      }
      break;
    }
  }

  if (capture)
  {
    char buf[4096];
    ssize_t n;
    while ((n = read(pipefd[0], buf, sizeof buf)) > 0)
    {
      if (len + (size_t)n > cap)
      {
        while (len + (size_t)n > cap) cap *= 2;
        out = realloc(out, cap);
      }
      memcpy(out + len, buf, (size_t)n);
      len += (size_t)n;
    }
    close(pipefd[0]);
  }

  int code;
  if (timedOut) code = 124;
  else if (WIFEXITED(status)) code = WEXITSTATUS(status);
  else if (WIFSIGNALED(status)) code = 128 + WTERMSIG(status);
  else code = 1;

  wrenSetSlotNewList(vm, 0);
  wrenSetSlotDouble(vm, 5, code);
  wrenInsertInList(vm, 0, -1, 5);
  wrenSetSlotBytes(vm, 5, out, len);
  wrenInsertInList(vm, 0, -1, 5);

  free(out);
  for (int i = 0; i < argc; i++) free(argv[i]);
  free(argv);
}

void sysTime(WrenVM* vm)
{
  wrenSetSlotDouble(vm, 0, (double)time(NULL));
}

static void writeAll(int fd, const char* text, int length)
{
  while (length > 0)
  {
    ssize_t n = write(fd, text, (size_t)length);
    if (n < 0) { if (errno == EINTR) continue; return; }
    text += n;
    length -= (int)n;
  }
}

void sysOut(WrenVM* vm)
{
  int length;
  const char* text = wrenGetSlotBytes(vm, 1, &length);
  writeAll(STDOUT_FILENO, text, length);
}

void sysErr(WrenVM* vm)
{
  int length;
  const char* text = wrenGetSlotBytes(vm, 1, &length);
  writeAll(STDERR_FILENO, text, length);
}

void sysExit(WrenVM* vm)
{
  exit((int)wrenGetSlotDouble(vm, 1));
}

/* ---- rozszerzenie: exec / spawn / wait / sygnały ------------------------ */

static char** listToArgv(WrenVM* vm, int listSlot, int tmpSlot, int* argcOut)
{
  int argc = wrenGetListCount(vm, listSlot);
  if (argc < 1) return NULL;
  char** argv = calloc((size_t)argc + 1, sizeof(char*));
  for (int i = 0; i < argc; i++)
  {
    wrenGetListElement(vm, listSlot, i, tmpSlot);
    argv[i] = strdup(wrenGetSlotString(vm, tmpSlot));
  }
  *argcOut = argc;
  return argv;
}

static void freeArgv(char** argv, int argc)
{
  for (int i = 0; i < argc; i++) free(argv[i]);
  free(argv);
}

// Przekierowuje stdout+stderr do pliku (jak `> plik 2>&1`).
static void redirectToLog(const char* path)
{
  if (path == NULL) return;
  int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0666);
  if (fd >= 0) { dup2(fd, STDOUT_FILENO); dup2(fd, STDERR_FILENO); close(fd); }
}

static int decodeStatus(int status)
{
  if (WIFEXITED(status)) return WEXITSTATUS(status);
  if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
  return 1;
}

void sysExec(WrenVM* vm)
{
  wrenEnsureSlots(vm, 5);
  int argc = 0;
  char** argv = listToArgv(vm, 1, 4, &argc);
  if (argv == NULL) { abortWith(vm, "argv jest puste"); return; }
  const char* log = (wrenGetSlotType(vm, 2) == WREN_TYPE_STRING)
      ? wrenGetSlotString(vm, 2) : NULL;

  fflush(NULL);
  signal(SIGPIPE, SIG_DFL);
  redirectToLog(log);
  execvp(argv[0], argv);

  int err = errno;
  freeArgv(argv, argc);
  char message[256];
  snprintf(message, sizeof message, "exec nie powiodło się: %s", strerror(err));
  abortWith(vm, message);
}

void sysSpawn(WrenVM* vm)
{
  wrenEnsureSlots(vm, 5);
  int argc = 0;
  char** argv = listToArgv(vm, 1, 4, &argc);
  if (argv == NULL) { abortWith(vm, "argv jest puste"); return; }
  const char* log = (wrenGetSlotType(vm, 2) == WREN_TYPE_STRING)
      ? strdup(wrenGetSlotString(vm, 2)) : NULL;

  fflush(NULL);
  pid_t pid = fork();
  if (pid < 0) { abortWith(vm, "fork nie powiodło się"); return; }
  if (pid == 0)
  {
    signal(SIGPIPE, SIG_DFL);
    int devnull = open("/dev/null", O_RDONLY);   // jak zadanie w tle w bashu
    if (devnull >= 0) { dup2(devnull, STDIN_FILENO); close(devnull); }
    redirectToLog(log);
    execvp(argv[0], argv);
    _exit(127);
  }
  free((void*)log);
  freeArgv(argv, argc);
  wrenSetSlotDouble(vm, 0, (double)pid);
}

void sysPoll(WrenVM* vm)
{
  int status;
  pid_t pid = (pid_t)wrenGetSlotDouble(vm, 1);
  pid_t r = waitpid(pid, &status, WNOHANG);
  if (r == 0) wrenSetSlotDouble(vm, 0, -1);
  else if (r == pid) wrenSetSlotDouble(vm, 0, decodeStatus(status));
  else wrenSetSlotDouble(vm, 0, 255);
}

void sysWait(WrenVM* vm)
{
  int status;
  pid_t pid = (pid_t)wrenGetSlotDouble(vm, 1);
  pid_t r;
  do { r = waitpid(pid, &status, 0); } while (r < 0 && errno == EINTR);
  wrenSetSlotDouble(vm, 0, r == pid ? decodeStatus(status) : 255);
}

void sysKill(WrenVM* vm)
{
  kill((pid_t)wrenGetSlotDouble(vm, 1), (int)wrenGetSlotDouble(vm, 2));
}

static volatile pid_t watchedPid = 0;

static void onTermSignal(int sig)
{
  if (watchedPid > 0)
  {
    kill(watchedPid, SIGTERM);
    waitpid(watchedPid, NULL, 0);
  }
  signal(sig, SIG_DFL);
  raise(sig);
}

void sysWatch(WrenVM* vm)
{
  watchedPid = (pid_t)wrenGetSlotDouble(vm, 1);
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_handler = onTermSignal;
  sigemptyset(&sa.sa_mask);
  sigaction(SIGINT, &sa, NULL);
  sigaction(SIGTERM, &sa, NULL);
}

void sysUnwatch(WrenVM* vm)
{
  (void)vm;
  watchedPid = 0;
  signal(SIGINT, SIG_DFL);
  signal(SIGTERM, SIG_DFL);
}

void sysSleep(WrenVM* vm)
{
  double seconds = wrenGetSlotDouble(vm, 1);
  struct timespec ts;
  ts.tv_sec = (time_t)seconds;
  ts.tv_nsec = (long)((seconds - (double)ts.tv_sec) * 1e9);
  while (nanosleep(&ts, &ts) != 0 && errno == EINTR) {}
}

void sysIsSocket(WrenVM* vm)
{
  struct stat st;
  wrenSetSlotBool(vm, 0, stat(wrenGetSlotString(vm, 1), &st) == 0 &&
                         S_ISSOCK(st.st_mode));
}

void sysUid(WrenVM* vm)
{
  wrenSetSlotDouble(vm, 0, (double)geteuid());
}

void sysSelfExe(WrenVM* vm)
{
  char buf[4096];
  ssize_t n = readlink("/proc/self/exe", buf, sizeof buf - 1);
  if (n < 0) { abortWith(vm, "nie można ustalić ścieżki runnera"); return; }
  buf[n] = '\0';
  wrenSetSlotString(vm, 0, buf);
}
