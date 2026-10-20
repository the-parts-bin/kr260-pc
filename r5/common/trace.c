#include <stdarg.h>
#include "fmt.h"
#include "rsc_table.h"
#include "trace.h"

static unsigned int trace_pos;

void trace(const char *fmt, ...)
{
	char line[128];
	va_list ap;
	int n, i;

	va_start(ap, fmt);
	n = vsnfmt(line, sizeof(line), fmt, ap);
	va_end(ap);
	if (n > (int)sizeof(line) - 1)
		n = sizeof(line) - 1;

	if (trace_pos + n + 1 > TRACE_BUF_SIZE)
		trace_pos = 0;
	for (i = 0; i < n; i++)
		trace_buf[trace_pos++] = line[i];
	/* Linux prints up to the first NUL */
	trace_buf[trace_pos] = '\0';
}
