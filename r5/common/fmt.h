#ifndef FMT_H
#define FMT_H

#include <stdarg.h>
#include <stddef.h>

/* Minimal formatter: %c %s %d %u %x %p %%, with optional 0-padding/width. */
int vsnfmt(char *buf, size_t size, const char *fmt, va_list ap);
int snfmt(char *buf, size_t size, const char *fmt, ...)
	__attribute__((format(printf, 3, 4)));

#endif
