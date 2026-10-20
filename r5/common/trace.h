#ifndef TRACE_H
#define TRACE_H

/*
 * printf-style log into the remoteproc trace buffer. Read it from Linux:
 *   cat /sys/kernel/debug/remoteproc/remoteprocN/trace0
 * The buffer wraps around (restarting from the top) when full.
 */
void trace(const char *fmt, ...) __attribute__((format(printf, 1, 2)));

#endif
