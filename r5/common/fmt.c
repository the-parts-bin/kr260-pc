#include <stdint.h>
#include "fmt.h"

struct out {
	char *buf;
	size_t size;
	size_t pos;
};

static void put(struct out *o, char c)
{
	if (o->pos + 1 < o->size)
		o->buf[o->pos] = c;
	o->pos++;
}

static void put_uint(struct out *o, uint32_t v, unsigned int base,
		     unsigned int width, char pad)
{
	char tmp[11];
	unsigned int n = 0;

	do {
		unsigned int d = v % base;

		tmp[n++] = d < 10 ? '0' + d : 'a' + d - 10;
		v /= base;
	} while (v);
	while (width > n) {
		put(o, pad);
		width--;
	}
	while (n)
		put(o, tmp[--n]);
}

int vsnfmt(char *buf, size_t size, const char *fmt, va_list ap)
{
	struct out o = { buf, size, 0 };

	for (; *fmt; fmt++) {
		unsigned int width = 0;
		char pad = ' ';

		if (*fmt != '%') {
			put(&o, *fmt);
			continue;
		}
		fmt++;
		if (*fmt == '0') {
			pad = '0';
			fmt++;
		}
		while (*fmt >= '0' && *fmt <= '9')
			width = width * 10 + (*fmt++ - '0');

		switch (*fmt) {
		case 'c':
			put(&o, (char)va_arg(ap, int));
			break;
		case 's': {
			const char *s = va_arg(ap, const char *);

			while (*s)
				put(&o, *s++);
			break;
		}
		case 'd': {
			int v = va_arg(ap, int);

			if (v < 0) {
				put(&o, '-');
				v = -v;
			}
			put_uint(&o, (uint32_t)v, 10, width, pad);
			break;
		}
		case 'u':
			put_uint(&o, va_arg(ap, unsigned int), 10, width, pad);
			break;
		case 'x':
			put_uint(&o, va_arg(ap, unsigned int), 16, width, pad);
			break;
		case 'p':
			put(&o, '0');
			put(&o, 'x');
			put_uint(&o, (uintptr_t)va_arg(ap, void *), 16, 8, '0');
			break;
		case '%':
			put(&o, '%');
			break;
		default:
			put(&o, '%');
			put(&o, *fmt);
			break;
		}
	}
	if (size)
		buf[o.pos < size ? o.pos : size - 1] = '\0';
	return (int)o.pos;
}

int snfmt(char *buf, size_t size, const char *fmt, ...)
{
	va_list ap;
	int n;

	va_start(ap, fmt);
	n = vsnfmt(buf, size, fmt, ap);
	va_end(ap);
	return n;
}
