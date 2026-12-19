/*
    Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
    See LICENSE file for details.

    Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
    SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
*/

/*
 * Child processes and the environment.
 */

#include "internal.h"

/* TARGET_OS_OSX tells macOS from Apple's other systems: iOS, iPadOS and
   their simulators define __APPLE__ as macOS does and have no libproc. */
#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

/*
 * A child process.
 */

/* This part is compiled on Linux, OpenBSD, FreeBSD and macOS only.
   Anywhere else, Apple's systems other than macOS included,
   hilde_process_spawn answers -1 and Standard.Process.spawnProcess answers
   None, as the poller does on a platform without a backend: a refusal, not
   a child that silently never starts. */
#if defined(__linux__) || defined(__OpenBSD__) || defined(__FreeBSD__) || \
    (defined(__APPLE__) && TARGET_OS_OSX)

#if defined(__APPLE__) && TARGET_OS_OSX
#include <libproc.h>

/* One past the highest descriptor open in this process, at most limit; limit
   when the kernel does not say.  macOS has no closefrom, and its limit of
   descriptors is often a million or more: closing one by one up to it costs
   the child of every spawn close to half a second.  The list is read before
   the fork; a descriptor that C code on another thread opens without
   close-on-exec between the list and the fork can reach the child, as for
   the exec of such code itself. */
static long hilde_process_fd_end(long limit) {
  extern void* calloc(size_t count, size_t size);
  extern void free(void* ptr);
  struct proc_fdinfo* fds;
  int bytes;
  int got;
  long end = 0;
  int i;

  bytes = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, NULL, 0);
  if (bytes <= 0) {
    return limit;
  }
  /* Room for a few more than the kernel counted a moment ago. */
  bytes += 32 * (int) sizeof(struct proc_fdinfo);
  fds = (struct proc_fdinfo*) calloc((size_t) bytes, 1);
  if (fds == NULL) {
    return limit;
  }
  got = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, fds, bytes);
  if (got <= 0 || got >= bytes) {
    free(fds);
    return limit;
  }
  for (i = 0; i < got / (int) sizeof(struct proc_fdinfo); i++) {
    if ((long) fds[i].proc_fd + 1 > end) {
      end = (long) fds[i].proc_fd + 1;
    }
  }
  free(fds);
  return end < limit ? end : limit;
}
#endif

/* Move a descriptor above the standard three.  A pipe made while the process
   has closed its stdin can come back as 0, and dup2 onto 0 in the child
   would then be a no-op on the wrong file.  Returns the (maybe new)
   descriptor, close-on-exec, or -1. */
static int hilde_process_lift(int fd) {
  int lifted;

  if (fd > 2) {
    return fd;
  }
  lifted = fcntl(fd, F_DUPFD, 3);
  close(fd);
  return hilde_file_mark_close_on_exec(lifted);
}

/* Make one pipe whose two ends are both above 2 and close-on-exec.
   1 or 0. */
static int hilde_process_pipe(int* ends) {
  int fds[2];

  if (hilde_pipe_open(fds) == 0) {
    return 0;
  }
  fds[0] = hilde_process_lift(fds[0]);
  fds[1] = hilde_process_lift(fds[1]);
  if (fds[0] < 0 || fds[1] < 0) {
    if (fds[0] >= 0) {
      close(fds[0]);
    }
    if (fds[1] >= 0) {
      close(fds[1]);
    }
    return 0;
  }
  ends[0] = fds[0];
  ends[1] = fds[1];
  return 1;
}

static void hilde_process_close_pair(int* ends) {
  close(ends[0]);
  close(ends[1]);
}

/* Send err to the parent through the status pipe fd.  Called in the child
   between fork and exec, so it uses write only, which is async-signal-safe.
   A write cut short by a signal is made again; the few bytes of an int go
   into a pipe in one piece, so there is no short write.  Any other failure
   cannot be handled in the child: the parent then reads end of file and
   learns from the exit status 127 that nothing ran. */
static void hilde_process_report(int fd, int err) {
  ssize_t put;

  do {
    put = write(fd, &err, sizeof(err));
  } while (put < 0 && errno == EINTR);
}

/* The actions of SIGINT and SIGQUIT before hilde_process_hold_keys
   ignored them, and whether they are ignored now.  They belong to the
   process, as the actions themselves do; a second hold before the end of
   the first changes nothing. */
static hilde_sigaction_t hilde_process_kept_int;
static hilde_sigaction_t hilde_process_kept_quit;
static int hilde_process_keys_held = 0;
static pthread_mutex_t hilde_process_keys_lock = PTHREAD_MUTEX_INITIALIZER;

/* Start the programme at path with count arguments packed into block, each
   followed by a zero byte; the first is what the child sees as its own
   name.  A block of length bytes that does not hold count such texts is
   refused.  The child's standard input, output and error are three pipes; the
   parent's ends go into ends in that order (the end to write the child's
   input into, then the two ends to read from).  The process id, or -1 when
   anything failed, including a failure in the child between the fork and
   the exec or of execve(2) itself, which is reported back rather than
   discovered later as an exit status of 127.

   There is no PATH search: path is used as it stands, so a programme names
   its binary rather than letting the environment choose one.

   Every descriptor above 2 is closed in the child, whatever flags it
   carries (closefrom(3)): a descriptor opened by C code this file does not
   control, without close-on-exec, would otherwise reach every child.  One
   descriptor is kept until the exec: the status pipe, moved to 3 and
   marked close-on-exec, so that a successful exec closes it, and the
   child writes errno into it when any step before the exec fails or the
   exec itself does.

   envp is the environment the child gets, borrowed for the call: environ
   for hilde_process_spawn, a list of its own for hilde_process_spawn_env.

   terminal is -2 for a child that keeps the standard input, output and
   error of this process, hilde_process_spawn_inherited: no pipe is made
   and ends is not written.  While the keys are held by
   hilde_process_hold_keys the child gets the actions of SIGINT and
   SIGQUIT back that the process had before, as system(3) gives them back:
   an action that was ignored stays ignored, a handler becomes the default
   at the exec.

   terminal is -1 for the three pipes.  Otherwise it is the subsidiary side
   of a pseudo-terminal, above 2, and the child gets it as its standard
   input, output and error instead: it starts a session of its own with
   setsid(2), so that it has no controlling terminal, and takes this one as
   its controlling terminal with TIOCSCTTY, so that the keys of the terminal
   send their signals to it and a shell in it can run jobs.  No pipe is
   made then and ends is not written; the parent keeps its copy of
   terminal, and closes it.

   kept is -1, or a descriptor the child gets as HILDE_PROCESS_KEPT and
   keeps through the exec.  It is moved above that number first, so that
   neither the standard three nor the status pipe is put over it; the
   parent keeps its own. */
static int32_t hilde_process_spawn_with(const uint8_t* path, const uint8_t* block,
                                        size_t length, size_t count, char** envp,
                                        int terminal, int kept, int* ends) {
#if defined(__linux__) && !defined(__ANDROID__)
  /* glibc declares it void and hides it under -std=c17; OpenBSD's
     unistd.h declares it int and shows it, so a declaration of ours there
     would be a conflicting-types error.  bionic has no closefrom at any
     API level (NDK 30, levels 24 to 35; close_range from 34 on), and
     macOS has none either, so there the child closes the descriptors one
     by one, up to the limit read before the fork, on macOS up to the
     highest one open then. */
  extern void closefrom(int lowfd);
#endif
  extern void* calloc(size_t count, size_t size);
  extern void free(void* ptr);
  char** argv;
  int input[2] = { -1, -1 };
  int output[2] = { -1, -1 };
  int errors[2] = { -1, -1 };
  int status[2];
  const int piped = (terminal == -1);
  const int inherited = (terminal == -2);
  pid_t pid;
#if defined(__ANDROID__) || defined(__APPLE__)
  long open_max;
  long fd;
#endif
  size_t i;
  size_t at;
  int child_errno;
  ssize_t got;

  if (count == 0 || !hilde_packed_holds(block, length, count)) {
    return -1;
  }
  argv = (char**) calloc(count + 1, sizeof(char*));
  if (argv == NULL) {
    return -1;
  }
  at = 0;
  for (i = 0; i < count; i++) {
    argv[i] = (char*) (block + at);
    at += strlen((const char*) (block + at)) + 1;
  }
  argv[count] = NULL;

  if (piped && hilde_process_pipe(input) == 0) {
    free(argv);
    return -1;
  }
  if (piped && hilde_process_pipe(output) == 0) {
    hilde_process_close_pair(input);
    free(argv);
    return -1;
  }
  if (piped && hilde_process_pipe(errors) == 0) {
    hilde_process_close_pair(input);
    hilde_process_close_pair(output);
    free(argv);
    return -1;
  }
  if (hilde_process_pipe(status) == 0) {
    if (piped) {
      hilde_process_close_pair(input);
      hilde_process_close_pair(output);
      hilde_process_close_pair(errors);
    }
    free(argv);
    return -1;
  }

#if defined(__ANDROID__) || defined(__APPLE__)
  open_max = sysconf(_SC_OPEN_MAX);
#if defined(__APPLE__) && TARGET_OS_OSX
  open_max = hilde_process_fd_end(open_max);
#endif
#endif
  pid = fork();
  if (pid < 0) {
    if (piped) {
      hilde_process_close_pair(input);
      hilde_process_close_pair(output);
      hilde_process_close_pair(errors);
    }
    hilde_process_close_pair(status);
    free(argv);
    return -1;
  }
  if (pid == 0) {
    /* The child.  Only calls that are safe between fork and exec. */
    if (kept >= 0) {
      kept = fcntl(kept, F_DUPFD, HILDE_PROCESS_KEPT + 1);
      if (kept < 0) {
        hilde_process_report(status[1], errno);
        _exit(127);
      }
    }
    if (piped) {
      if (dup2(input[0], 0) < 0 || dup2(output[1], 1) < 0 ||
          dup2(errors[1], 2) < 0) {
        hilde_process_report(status[1], errno);
        _exit(127);
      }
    } else if (inherited) {
      if (hilde_process_keys_held != 0
          && (hilde_libc_sigaction(SIGINT, &hilde_process_kept_int, NULL) != 0
              || hilde_libc_sigaction(SIGQUIT, &hilde_process_kept_quit, NULL) != 0)) {
        hilde_process_report(status[1], errno);
        _exit(127);
      }
    } else if (setsid() < 0 || ioctl(terminal, TIOCSCTTY, 0) < 0
               || dup2(terminal, 0) < 0 || dup2(terminal, 1) < 0
               || dup2(terminal, 2) < 0) {
      hilde_process_report(status[1], errno);
      _exit(127);
    }
    /* A failure from here to the exec is written into the status pipe as
       well, so that the parent sees a failed start and not an end of file,
       which it takes for a successful exec.  When the move to 3 fails, the
       pipe is still open under its own number. */
    if (status[1] != 3) {
      if (dup2(status[1], 3) < 0) {
        child_errno = errno;
        hilde_process_report(status[1], child_errno);
        _exit(127);
      }
    }
    if (fcntl(3, F_SETFD, FD_CLOEXEC) != 0) {
      child_errno = errno;
      hilde_process_report(3, child_errno);
      _exit(127);
    }
    if (kept >= 0 && dup2(kept, HILDE_PROCESS_KEPT) < 0) {
      child_errno = errno;
      hilde_process_report(3, child_errno);
      _exit(127);
    }
#if defined(__ANDROID__) || defined(__APPLE__)
    for (fd = (kept >= 0) ? HILDE_PROCESS_KEPT + 1 : HILDE_PROCESS_KEPT; fd < open_max; fd++) {
      (void) close((int) fd);
    }
#else
    closefrom((kept >= 0) ? HILDE_PROCESS_KEPT + 1 : HILDE_PROCESS_KEPT);
#endif
    /* An ignored signal stays ignored across an exec: the child gets the
       default for SIGPIPE back, which the programme ignores for itself. */
#ifdef SIGPIPE
    signal(SIGPIPE, SIG_DFL);
#endif
    execve((const char*) path, argv, envp);
    hilde_process_report(3, errno);
    _exit(127);
  }

  /* The parent.  Its copies of the child's ends are closed first: an input
     pipe whose read end the parent still holds never reports end of file to
     anyone, and an output pipe whose write end it holds never ends. */
  free(argv);
  if (piped) {
    close(input[0]);
    close(output[1]);
    close(errors[1]);
  }
  close(status[1]);
  do {
    got = read(status[0], &child_errno, sizeof(child_errno));
  } while (got < 0 && errno == EINTR);
  close(status[0]);
  if (got != 0) {
    /* A step in the child failed, and nothing ran; or the read failed,
       and whether the child runs is not known, so it is ended.  Either way
       the process id is collected here so that it does not become a
       zombie, and a running child does not hold the wait. */
    extern int kill(pid_t pid, int sig);
    int reaped;

    if (got < 0) {
      (void) kill(pid, SIGKILL);
    }
    if (piped) {
      close(input[1]);
      close(output[0]);
      close(errors[0]);
    }
    while (waitpid(pid, &reaped, 0) < 0 && errno == EINTR) {
    }
    return -1;
  }
  if (piped) {
    ends[0] = input[1];
    ends[1] = output[0];
    ends[2] = errors[0];
  }
  return (int32_t) pid;
}

/* The child inherits the environment of this process. */
int32_t hilde_process_spawn(const uint8_t* path, const uint8_t* block,
                            size_t length, size_t count, int* ends) {
  extern char** environ;

  return hilde_process_spawn_with(path, block, length, count, environ, -1, -1, ends);
}

/* As hilde_process_spawn, and the child gets the descriptor kept as
   HILDE_PROCESS_KEPT.  -1 for a negative kept too. */
int32_t hilde_process_spawn_keeping(const uint8_t* path, const uint8_t* block,
                                    size_t length, size_t count, int32_t kept, int* ends) {
  extern char** environ;

  if (kept < 0) {
    return -1;
  }
  return hilde_process_spawn_with(path, block, length, count, environ, -1, (int) kept, ends);
}

/* The child keeps the standard input, output and error of this process
   and inherits its environment; the process id, or -1 as for
   hilde_process_spawn. */
int32_t hilde_process_spawn_inherited(const uint8_t* path, const uint8_t* block,
                                      size_t length, size_t count) {
  extern char** environ;

  return hilde_process_spawn_with(path, block, length, count, environ, -2, -1, NULL);
}

/* With on 1, SIGINT and SIGQUIT are ignored, as system(3) ignores them
   while its child runs, so that the keys of the terminal end the child
   and not this process; with on 0 their earlier actions come back.  1
   when the actions are as asked, 0 when the system refused one, and then
   nothing is changed. */
int32_t hilde_process_hold_keys(int32_t on) {
  hilde_sigaction_t ignore;
  int32_t done = 1;

  if (pthread_mutex_lock(&hilde_process_keys_lock) != 0) {
    return 0;
  }
  if (on != 0 && hilde_process_keys_held == 0) {
    memset(&ignore, 0, sizeof ignore);
    HILDE_SIGACTION_HANDLER(ignore) = SIG_IGN;
    if (hilde_libc_sigaction(SIGINT, &ignore, &hilde_process_kept_int) != 0) {
      done = 0;
    } else if (hilde_libc_sigaction(SIGQUIT, &ignore, &hilde_process_kept_quit) != 0) {
      (void) hilde_libc_sigaction(SIGINT, &hilde_process_kept_int, NULL);
      done = 0;
    } else {
      hilde_process_keys_held = 1;
    }
  } else if (on == 0 && hilde_process_keys_held != 0) {
    if (hilde_libc_sigaction(SIGINT, &hilde_process_kept_int, NULL) != 0
        || hilde_libc_sigaction(SIGQUIT, &hilde_process_kept_quit, NULL) != 0) {
      done = 0;
    }
    hilde_process_keys_held = 0;
  }
  if (pthread_mutex_unlock(&hilde_process_keys_lock) != 0) {
    return 0;
  }
  return done;
}

/* Ends this process by the signal number, with its default action, as a
   child ended by it ended: the action is set back to the default and the
   signal raised.  It returns only when the number is no signal or its
   default action does not end a process, with 0. */
int32_t hilde_process_end_by_signal(int32_t number) {
  if (number <= 0 || signal((int) number, SIG_DFL) == SIG_ERR) {
    return 0;
  }
  (void) raise((int) number);
  return 0;
}

/* Ends this process with exit(3) and code, as a child that ended with
   that status; answers 0 only where exit does not end it. */
int32_t hilde_process_exit(int32_t code) {
  extern void exit(int status);

  exit((int) code);
  return 0;
}

/* The child gets only the env_count texts of env_block, each "name=value"
   followed by a zero byte, nothing of the environment of this process; 0
   texts give it an empty environment.  A block that does not hold
   env_count such texts is refused with -1, as an argument block is. */
static int32_t hilde_process_spawn_env_on(const uint8_t* path, const uint8_t* block,
                                          size_t length, size_t count,
                                          const uint8_t* env_block, size_t env_length,
                                          size_t env_count, int terminal, int* ends) {
  extern void* calloc(size_t count, size_t size);
  extern void free(void* ptr);
  /* Owned here, freed below on every path; the texts it points to belong
     to env_block, which the caller keeps for the call. */
  char** envp;
  size_t i;
  size_t at;
  int32_t pid;

  if (env_count == 0) {
    if (env_length != 0) {
      return -1;
    }
  } else if (!hilde_packed_holds(env_block, env_length, env_count)) {
    return -1;
  }
  if (env_count == SIZE_MAX) {
    return -1;
  }
  envp = (char**) calloc(env_count + 1, sizeof(char*));
  if (envp == NULL) {
    return -1;
  }
  at = 0;
  for (i = 0; i < env_count; i++) {
    envp[i] = (char*) (env_block + at);
    at += strlen((const char*) (env_block + at)) + 1;
  }
  envp[env_count] = NULL;
  pid = hilde_process_spawn_with(path, block, length, count, envp, terminal, -1, ends);
  free(envp);
  return pid;
}

int32_t hilde_process_spawn_env(const uint8_t* path, const uint8_t* block,
                                size_t length, size_t count,
                                const uint8_t* env_block, size_t env_length,
                                size_t env_count, int* ends) {
  return hilde_process_spawn_env_on(path, block, length, count, env_block,
                                    env_length, env_count, -1, ends);
}

/* Whether the variable entry, "name=value" as environ holds it, has its
   name among the env_count texts of env_block, each "name=value" and a zero
   byte.  An entry without = has no name and matches none. */
static int hilde_environment_named(const uint8_t* env_block, size_t env_count,
                                   const char* entry) {
  const char* equals = strchr(entry, '=');
  size_t name_length;
  size_t i;
  size_t at = 0;

  if (equals == NULL) {
    return 0;
  }
  name_length = (size_t) (equals - entry) + 1;
  for (i = 0; i < env_count; i++) {
    const char* given = (const char*) (env_block + at);
    size_t given_length = strlen(given);

    if (given_length >= name_length && memcmp(given, entry, name_length) == 0) {
      return 1;
    }
    at += given_length + 1;
  }
  return 0;
}

/* Runs the programme at path in place of this process with execve(2), with
   count arguments packed into block as hilde_process_spawn takes them.
   The process keeps its id and its descriptors, those marked close-on-exec
   aside.  mode 0 gives the programme the environment of this process,
   mode 1 only the env_count texts of env_block, each "name=value" and a
   zero byte, and mode 2 the environment of this process with those texts
   in place of the variables of the same name.

   It returns only when the programme does not run: the length of the
   reason strerror(3) gives for the failure of execve, with its first
   min(length, capacity) bytes copied to into, or -1 when a block does not
   hold its texts, the mode is none of the three or no memory was had.
   argv and envp are owned here and freed on every path that returns; the
   texts they point to belong to block, env_block and environ. */
int64_t hilde_process_replace(const uint8_t* path, const uint8_t* block,
                              size_t length, size_t count,
                              const uint8_t* env_block, size_t env_length,
                              size_t env_count, int32_t mode,
                              uint8_t* into, size_t capacity) {
  extern char** environ;
  extern void* calloc(size_t count, size_t size);
  extern void free(void* ptr);
  char** argv;
  char** envp;
  size_t i;
  size_t at;
  size_t kept;
  size_t put;
  int err;
  const char* reason;
  size_t said;

  if (count == 0 || count == SIZE_MAX || !hilde_packed_holds(block, length, count)) {
    return -1;
  }
  if (env_count == 0) {
    if (env_length != 0) {
      return -1;
    }
  } else if (!hilde_packed_holds(env_block, env_length, env_count)) {
    return -1;
  }
  if (mode < 0 || mode > 2) {
    return -1;
  }
  argv = (char**) calloc(count + 1, sizeof(char*));
  if (argv == NULL) {
    return -1;
  }
  at = 0;
  for (i = 0; i < count; i++) {
    argv[i] = (char*) (block + at);
    at += strlen((const char*) (block + at)) + 1;
  }
  argv[count] = NULL;
  envp = environ;
  if (mode != 0) {
    kept = 0;
    if (mode == 2) {
      while (environ[kept] != NULL) {
        kept++;
      }
    }
    if (kept >= SIZE_MAX - env_count) {
      free(argv);
      return -1;
    }
    envp = (char**) calloc(kept + env_count + 1, sizeof(char*));
    if (envp == NULL) {
      free(argv);
      return -1;
    }
    put = 0;
    at = 0;
    for (i = 0; i < env_count; i++) {
      envp[put] = (char*) (env_block + at);
      put++;
      at += strlen((const char*) (env_block + at)) + 1;
    }
    for (i = 0; i < kept; i++) {
      if (!hilde_environment_named(env_block, env_count, environ[i])) {
        envp[put] = environ[i];
        put++;
      }
    }
    envp[put] = NULL;
  }
  execve((const char*) path, argv, envp);
  err = errno;
  free(argv);
  if (mode != 0) {
    free(envp);
  }
  reason = strerror(err);
  said = strlen(reason);
  memcpy(into, reason, said < capacity ? said : capacity);
  return (int64_t) said;
}

/* A pseudo-terminal of rows and columns: its manager side into ends[0]
   and its subsidiary side into ends[1], both above 2 and close-on-exec,
   the subsidiary opened without becoming the controlling terminal of this
   process.  1 on success, 0 when the system has no terminal left or
   refused, and then nothing stays open.  posix_openpt(3) and its three
   companions are POSIX on all four systems; openpty(3) is not, and lives
   in libutil on two of them.  ptsname(3) answers in a buffer of libc that
   the next call overwrites, so the name is used under a lock. */
static pthread_mutex_t hilde_pty_lock = PTHREAD_MUTEX_INITIALIZER;

/* fd marked close-on-exec and above 2, or -1 with fd closed. */
static int hilde_pty_keep(int fd) {
  fd = hilde_file_mark_close_on_exec(fd);
  if (fd < 0) {
    return -1;
  }
  return hilde_process_lift(fd);
}

int32_t hilde_pty_open(uint16_t rows, uint16_t columns, int* ends) {
  extern int posix_openpt(int flags);
  extern int grantpt(int fd);
  extern int unlockpt(int fd);
  extern char* ptsname(int fd);
  struct winsize w;
  int manager;
  int subsidiary = -1;
  const char* name;

  if (rows == 0 || columns == 0) {
    return 0;
  }
  manager = posix_openpt(O_RDWR | O_NOCTTY);
  if (manager < 0) {
    return 0;
  }
  manager = hilde_pty_keep(manager);
  if (manager < 0) {
    return 0;
  }
  if (grantpt(manager) != 0 || unlockpt(manager) != 0) {
    close(manager);
    return 0;
  }
  if (pthread_mutex_lock(&hilde_pty_lock) != 0) {
    hilde_abort_internal("Hilde: the lock of the pseudo-terminals failed");
  }
  name = ptsname(manager);
  if (name != NULL) {
    do {
      subsidiary = open(name, O_RDWR | O_NOCTTY);
    } while (subsidiary < 0 && errno == EINTR);
  }
  if (pthread_mutex_unlock(&hilde_pty_lock) != 0) {
    hilde_abort_internal("Hilde: the lock of the pseudo-terminals failed");
  }
  if (subsidiary < 0) {
    close(manager);
    return 0;
  }
  subsidiary = hilde_pty_keep(subsidiary);
  if (subsidiary < 0) {
    close(manager);
    return 0;
  }
  memset(&w, 0, sizeof w);
  w.ws_row = rows;
  w.ws_col = columns;
  if (ioctl(manager, TIOCSWINSZ, &w) != 0) {
    close(subsidiary);
    close(manager);
    return 0;
  }
  ends[0] = manager;
  ends[1] = subsidiary;
  return 1;
}

/* Starts the programme as hilde_process_spawn or, when own_environment is
   1, as hilde_process_spawn_env does, on a new pseudo-terminal of rows and
   columns instead of three pipes: the child's standard input, output and
   error are its subsidiary side, which is the controlling terminal of the
   child's own session.  The manager side goes into ends[0]; what the
   programme writes there the child reads, what the child writes the
   programme reads there.  The process id, or -1 when anything failed, and
   then nothing stays open. */
int32_t hilde_process_spawn_terminal(const uint8_t* path, const uint8_t* block,
                                     size_t length, size_t count,
                                     const uint8_t* env_block, size_t env_length,
                                     size_t env_count, int32_t own_environment,
                                     uint16_t rows, uint16_t columns, int* ends) {
  extern char** environ;
  int pair[2];
  int32_t pid;

  if (hilde_pty_open(rows, columns, pair) == 0) {
    return -1;
  }
  if (own_environment != 0) {
    pid = hilde_process_spawn_env_on(path, block, length, count, env_block,
                                     env_length, env_count, pair[1], ends);
  } else {
    pid = hilde_process_spawn_with(path, block, length, count, environ, pair[1], -1, ends);
  }
  /* The child holds its own copies; the parent's would keep the terminal
     open after the child ended, and a read of the manager side would never
     see the end. */
  close(pair[1]);
  if (pid < 0) {
    close(pair[0]);
    return -1;
  }
  ends[0] = pair[0];
  return pid;
}

/* Wait for the child to end and say how.  The exit code (0 to 255) when it
   exited, 256 plus the signal number when a signal ended it, -1 when
   waitpid(2) failed.  One number rather than a structure, because Hilde
   receives one return value from C. */
typedef struct hilde_wait_call {
  pid_t pid;
  pid_t got;
  int status;
} hilde_wait_call_t;

static void hilde_process_wait_blocking(void* raw) {
  hilde_wait_call_t* call = (hilde_wait_call_t*) raw;

  do {
    call->got = waitpid(call->pid, &call->status, 0);
  } while (call->got < 0 && errno == EINTR);
}

#if defined(__linux__)
#include <sys/syscall.h>
#endif
/* A descriptor that can be read once the child pid has ended, or -1 where
   there is none: before Linux 5.3 and on every other system.  An Android
   app is killed at a call its filter does not know, so it is not made
   there. */
static int hilde_process_end_descriptor(pid_t pid) {
#if defined(__linux__) && defined(__NR_pidfd_open) && !defined(__ANDROID__)
  extern long syscall(long number, ...);

  return (int) syscall(__NR_pidfd_open, pid, 0);
#else
  (void) pid;
  return -1;
#endif
}

/* waitpid(2) for a task, which is parked and holds neither its worker nor a
   thread: until the descriptor above says that the child ended, and without
   one looking every 1 to 10 milliseconds.  At most milliseconds, or as long
   as it takes when that is negative.  The answer of waitpid, 0 when the
   child still runs. */
static pid_t hilde_process_wait_parked(pid_t pid, int64_t milliseconds, int* status) {
  int64_t deadline = hilde_task_now() + (milliseconds * 1000000);
  int64_t pause = 1000000;
  int watched = 0;

  for (;;) {
    int64_t left = INT64_MAX;
    int fd;
    pid_t got;

    do {
      got = waitpid(pid, status, WNOHANG);
    } while (got < 0 && errno == EINTR);
    if (got != 0) {
      return got;
    }
    if (milliseconds >= 0) {
      left = deadline - hilde_task_now();
      if (left <= 0) {
        return 0;
      }
    }
    fd = watched ? -1 : hilde_process_end_descriptor(pid);
    watched = 1;
    if (fd >= 0) {
      int limit = -1;

      if (milliseconds >= 0) {
        limit = hilde_task_poll_millis(deadline);
      }
      (void) hilde_task_poll_one(fd, POLLIN, limit);
      close(fd);
    } else {
      hilde_task_sleep_ns((left < pause) ? left : pause);
      pause = (pause < 5000000) ? pause * 2 : 10000000;
    }
  }
}

int32_t hilde_process_wait(int32_t pid) {
  hilde_wait_call_t call;
  int status;

  call.pid = (pid_t) pid;
  call.got = -1;
  call.status = 0;
  if (hilde_task_may_park()) {
    call.got = hilde_process_wait_parked(call.pid, -1, &call.status);
  } else {
    hilde_process_wait_blocking(&call);
  }
  status = call.status;
  if (call.got < 0) {
    return -1;
  }
  if (WIFEXITED(status)) {
    return (int32_t) WEXITSTATUS(status);
  }
  if (WIFSIGNALED(status)) {
    return 256 + (int32_t) WTERMSIG(status);
  }
  return -1;
}

/* Wait for the child at most milliseconds: waitpid(2) with WNOHANG, then
   10 ms of sleep, until the child ended or the time is up on the
   monotonic clock.  The encoding of hilde_process_wait, and -2 when the
   child still runs.  Without a monotonic clock the child is looked at
   once: a child that has not ended is still running, never a failed
   wait, so that it is not left unreaped behind a status. */
typedef struct hilde_wait_for_call {
  pid_t pid;
  uint32_t milliseconds;
  pid_t got;
  int status;
} hilde_wait_for_call_t;

static void hilde_process_wait_for_blocking(void* raw) {
  hilde_wait_for_call_t* call = (hilde_wait_for_call_t*) raw;
  int64_t start;
  int64_t now;

  start = hilde_time_monotonic_nanos();
  for (;;) {
    do {
      call->got = waitpid(call->pid, &call->status, WNOHANG);
    } while (call->got < 0 && errno == EINTR);
    if (call->got != 0) {
      return;
    }
    now = hilde_time_monotonic_nanos();
    if (start < 0 || now < 0) {
      return;
    }
    if ((now - start) / 1000000 >= (int64_t) call->milliseconds) {
      return;
    }
    /* poll(2) without descriptors sleeps 10 ms; an interrupted sleep is
       shorter, and the clock above decides the end. */
    (void) poll(NULL, 0, 10);
  }
}

int32_t hilde_process_wait_for(int32_t pid, uint32_t milliseconds) {
  hilde_wait_for_call_t call;
  int status;

  call.pid = (pid_t) pid;
  call.milliseconds = milliseconds;
  call.got = -1;
  call.status = 0;
  if (hilde_task_may_park()) {
    call.got = hilde_process_wait_parked(call.pid, (int64_t) milliseconds, &call.status);
  } else {
    hilde_process_wait_for_blocking(&call);
  }
  if (call.got == 0) {
    return -2;
  }
  if (call.got < 0) {
    return -1;
  }
  status = call.status;
  if (WIFEXITED(status)) {
    return (int32_t) WEXITSTATUS(status);
  }
  if (WIFSIGNALED(status)) {
    return 256 + (int32_t) WTERMSIG(status);
  }
  return -1;
}

/* End the child at once: SIGKILL.  1 when the signal was delivered. */
int hilde_process_kill(int32_t pid) {
  extern int kill(pid_t pid, int sig);

  return (kill((pid_t) pid, SIGKILL) == 0) ? 1 : 0;
}

/* Ask the child to end: SIGTERM.  1 when the signal was delivered. */
int hilde_process_terminate(int32_t pid) {
  extern int kill(pid_t pid, int sig);

  return (kill((pid_t) pid, SIGTERM) == 0) ? 1 : 0;
}

/* The number SIGTERM has on this platform, for a caller that wants to
   recognise its own request among the ways a child can end. */
int32_t hilde_process_sigterm(void) {
  return (int32_t) SIGTERM;
}

#else

#if defined(_WIN32)

/* Windows has neither fork nor exec: a child is started whole, through
   hilde_windows_spawn of internal.h.  A descriptor kept for the child, a
   pseudo-terminal and the replacement of this process are not built and
   answer as on a system without processes. */

/* The count texts of block as a list that ends with NULL, freed by the
   caller; NULL when block does not hold them or memory runs out. */
static char** hilde_process_texts(const uint8_t* block, size_t length, size_t count) {
  extern void* calloc(size_t count, size_t size);
  char** texts;
  size_t at = 0;
  size_t i;

  if (count == SIZE_MAX || (count == 0 && length != 0)
      || (count != 0 && !hilde_packed_holds(block, length, count))) {
    return NULL;
  }
  texts = (char**) calloc(count + 1, sizeof(char*));
  if (texts == NULL) {
    return NULL;
  }
  for (i = 0; i < count; i++) {
    texts[i] = (char*) (block + at);
    at += strlen((const char*) (block + at)) + 1;
  }
  return texts;
}

static int32_t hilde_process_spawn_with(const uint8_t* path, const uint8_t* block,
                                        size_t length, size_t count, char** envp,
                                        int piped, int* ends) {
  extern void free(void* ptr);
  char** argv;
  int32_t pid = -1;

  if (count == 0) {
    return -1;
  }
  argv = hilde_process_texts(block, length, count);
  if (argv == NULL) {
    return -1;
  }
  if (hilde_windows_spawn((const char*) path, argv, envp, piped, ends, &pid) == 0) {
    pid = -1;
  }
  free(argv);
  return pid;
}

int32_t hilde_process_spawn(const uint8_t* path, const uint8_t* block,
                            size_t length, size_t count, int* ends) {
  return hilde_process_spawn_with(path, block, length, count, NULL, 1, ends);
}

int32_t hilde_process_spawn_env(const uint8_t* path, const uint8_t* block,
                                size_t length, size_t count,
                                const uint8_t* env_block, size_t env_length,
                                size_t env_count, int* ends) {
  extern void free(void* ptr);
  char** envp = hilde_process_texts(env_block, env_length, env_count);
  int32_t pid;

  if (envp == NULL) {
    return -1;
  }
  pid = hilde_process_spawn_with(path, block, length, count, envp, 1, ends);
  free(envp);
  return pid;
}

int32_t hilde_process_spawn_inherited(const uint8_t* path, const uint8_t* block,
                                      size_t length, size_t count) {
  return hilde_process_spawn_with(path, block, length, count, NULL, 0, NULL);
}

int32_t hilde_process_wait(int32_t pid) {
  return hilde_windows_wait(pid, -1);
}

int32_t hilde_process_wait_for(int32_t pid, uint32_t milliseconds) {
  return hilde_windows_wait(pid, (int64_t) milliseconds);
}

int hilde_process_kill(int32_t pid) {
  return hilde_windows_end(pid);
}

/* Windows has no request to end that a programme without a window hears:
   the child is ended. */
int hilde_process_terminate(int32_t pid) {
  return hilde_windows_end(pid);
}


#else

int32_t hilde_process_spawn(const uint8_t* path, const uint8_t* block,
                            size_t length, size_t count, int* ends) {
  (void) path;
  (void) block;
  (void) length;
  (void) count;
  (void) ends;
  return -1;
}

int32_t hilde_process_spawn_env(const uint8_t* path, const uint8_t* block,
                                size_t length, size_t count,
                                const uint8_t* env_block, size_t env_length,
                                size_t env_count, int* ends) {
  (void) path;
  (void) block;
  (void) length;
  (void) count;
  (void) env_block;
  (void) env_length;
  (void) env_count;
  (void) ends;
  return -1;
}

int32_t hilde_process_spawn_inherited(const uint8_t* path, const uint8_t* block,
                                      size_t length, size_t count) {
  (void) path;
  (void) block;
  (void) length;
  (void) count;
  return -1;
}

int32_t hilde_process_wait(int32_t pid) {
  (void) pid;
  return -1;
}

int32_t hilde_process_wait_for(int32_t pid, uint32_t milliseconds) {
  (void) pid;
  (void) milliseconds;
  return -1;
}

int hilde_process_kill(int32_t pid) {
  (void) pid;
  return 0;
}

int hilde_process_terminate(int32_t pid) {
  (void) pid;
  return 0;
}

#endif

int32_t hilde_process_spawn_keeping(const uint8_t* path, const uint8_t* block,
                                    size_t length, size_t count, int32_t kept, int* ends) {
  (void) path;
  (void) block;
  (void) length;
  (void) count;
  (void) kept;
  (void) ends;
  return -1;
}

int64_t hilde_process_replace(const uint8_t* path, const uint8_t* block,
                              size_t length, size_t count,
                              const uint8_t* env_block, size_t env_length,
                              size_t env_count, int32_t mode,
                              uint8_t* into, size_t capacity) {
  (void) path;
  (void) block;
  (void) length;
  (void) count;
  (void) env_block;
  (void) env_length;
  (void) env_count;
  (void) mode;
  (void) into;
  (void) capacity;
  return -1;
}

int32_t hilde_process_hold_keys(int32_t on) {
  (void) on;
  return 0;
}

int32_t hilde_process_end_by_signal(int32_t number) {
  (void) number;
  return 0;
}

int32_t hilde_process_exit(int32_t code) {
  extern void exit(int status);

  exit((int) code);
  return 0;
}

int32_t hilde_process_sigterm(void) {
  return (int32_t) SIGTERM;
}

int32_t hilde_pty_open(uint16_t rows, uint16_t columns, int* ends) {
  (void) rows;
  (void) columns;
  (void) ends;
  return 0;
}

int32_t hilde_process_spawn_terminal(const uint8_t* path, const uint8_t* block,
                                     size_t length, size_t count,
                                     const uint8_t* env_block, size_t env_length,
                                     size_t env_count, int32_t own_environment,
                                     uint16_t rows, uint16_t columns, int* ends) {
  (void) path;
  (void) block;
  (void) length;
  (void) count;
  (void) env_block;
  (void) env_length;
  (void) env_count;
  (void) own_environment;
  (void) rows;
  (void) columns;
  (void) ends;
  return -1;
}

#endif

/* The value of the environment variable name of this process
   (Standard.File.environmentValue): -1 when it is not set, otherwise its
   length in bytes, with the first min(length, capacity) bytes copied to
   into.  A length above capacity is the caller's to refuse: a value cut to
   fit would be another value.  getenv is ISO C; it is declared here rather
   than through <stdlib.h>, as calloc is above and for the same reason.
   Declared in Standard.File with pragma Foreign_Import, so these types are
   exactly the ones the code generator declares. */
int64_t hilde_environment_value(uint8_t* name, uint8_t* into,
                                size_t capacity) {
  extern char* getenv(const char* name);
  const char* value = getenv((const char*) name);
  size_t length;

  if (value == NULL) {
    return -1;
  }
  length = strlen(value);
  memcpy(into, value, length < capacity ? length : capacity);
  return (int64_t) length;
}

/* The entry nth of the environment of this process, "name=value" as
   environ holds it (Standard.File.appendEnvironment): -1 when there are
   at most nth entries, otherwise its length in bytes, with the first
   min(length, capacity) bytes copied to into.  environ belongs to the C
   library and is only read; the entries before nth are counted on every
   call, which keeps no pointer into environ between two calls. */
int64_t hilde_environment_entry(size_t nth, uint8_t* into, size_t capacity) {
  extern char** environ;
  size_t i = 0;
  size_t length;

  if (environ == NULL) {
    return -1;
  }
  while (i < nth) {
    if (environ[i] == NULL) {
      return -1;
    }
    i++;
  }
  if (environ[nth] == NULL) {
    return -1;
  }
  length = strlen(environ[nth]);
  memcpy(into, environ[nth], length < capacity ? length : capacity);
  return (int64_t) length;
}

/* Sets the environment variable name of this process to value
   (Standard.File.setEnvironmentValue), in place of a value it had: 0 when
   it was set, -1 when setenv refused, as it does for a name that holds
   an equals sign and when memory runs out.  Both are ended by a zero
   byte, which the caller checked.  setenv is POSIX and copies both, so
   nothing of the caller is kept; it is declared here as getenv is above.
   Declared in Standard.File with pragma Foreign_Import, so these types
   are exactly the ones the code generator declares.  The environment
   belongs to the process: a thread that reads it while another sets it
   may read a value that is gone, so a programme sets it before it starts
   threads. */
int32_t hilde_environment_set(uint8_t* name, uint8_t* value) {
  extern int setenv(const char* name, const char* value, int overwrite);

  if (setenv((const char*) name, (const char*) value, 1) != 0) {
    return -1;
  }
  return 0;
}
