# 104-terminal

`Standard.Terminal` and the pseudo-terminals of `Standard.File`.

- 001: `/bin/sh` started on a pseudo-terminal with `spawnOnTerminal`:
  `echo` answers, `stty size` reads the size before and after
  `setTerminalSize`, and `exit 3` is the status `waitProcess` sees once
  the terminal was read to its end: a shell that leaves sets its
  terminal back with `TCSADRAIN`, which on OpenBSD waits until its
  output was read.
- 002: the programme starts itself on a pseudo-terminal; the child
  enters raw mode and stops in it, once by `abort` and once by a failed
  requires.  The parent sees raw mode while the child runs and a cooked
  terminal after it ended.

Every answer is waited for at most five seconds.
