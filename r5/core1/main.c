/*
 * RPU1 firmware: owns the PL video pattern generator (DisplayPort live video
 * underlay). Announces an "rpmsg-raw" channel (a /dev/rpmsgN on Linux).
 *
 * Commands (e.g. "r5msg 1 vid" on Linux, or from kr260-ui):
 *   pl on        start using the PL (sent by S90r5 once it is loaded)
 *   pl off       stop using the PL (send before unloading the bitstream)
 *   vid          report "vid ctrl=0x........ status=0x........"
 *   vid 0xHEX    set the control word, then report as above
 *   other        echoed back
 */
#include <string.h>
#include "fmt.h"
#include "hw.h"
#include "pl.h"
#include "rpmsg.h"
#include "trace.h"

#define LOCAL_ADDR	0x400

struct state {
	unsigned int count;
	int pl_on;
};

static int is_cmd(const char *data, size_t len, const char *cmd)
{
	size_t n = strlen(cmd);

	return len == n && memcmp(data, cmd, n) == 0;
}

static int starts_with(const char *data, size_t len, const char *prefix)
{
	size_t n = strlen(prefix);

	return len >= n && memcmp(data, prefix, n) == 0;
}

/* Parses an optionally 0x-prefixed hex number filling the whole buffer. */
static int parse_hex(const char *s, size_t len, uint32_t *out)
{
	uint32_t v = 0;
	size_t i = 0;

	if (len >= 2 && s[0] == '0' && (s[1] == 'x' || s[1] == 'X'))
		i = 2;
	if (i == len || len - i > 8)
		return -1;
	for (; i < len; i++) {
		char c = s[i];

		if (c >= '0' && c <= '9')
			v = v << 4 | (uint32_t)(c - '0');
		else if (c >= 'a' && c <= 'f')
			v = v << 4 | (uint32_t)(c - 'a' + 10);
		else if (c >= 'A' && c <= 'F')
			v = v << 4 | (uint32_t)(c - 'A' + 10);
		else
			return -1;
	}
	*out = v;
	return 0;
}

static void on_message(uint32_t src, uint32_t dst, const void *data,
		       size_t len, void *ctx)
{
	struct state *st = ctx;
	const char *msg = data;
	char reply[RPMSG_MAX_PAYLOAD];
	uint32_t ctrl;
	int n;

	(void)dst;
	st->count++;

	if (is_cmd(msg, len, "pl on")) {
		st->pl_on = 1;
		trace("PL enabled\n");
		n = snfmt(reply, sizeof(reply), "pl on");
	} else if (is_cmd(msg, len, "pl off")) {
		st->pl_on = 0;
		trace("PL disabled\n");
		n = snfmt(reply, sizeof(reply), "pl off");
	} else if (is_cmd(msg, len, "vid") || starts_with(msg, len, "vid ")) {
		if (!st->pl_on) {
			n = snfmt(reply, sizeof(reply), "pl off");
		} else if (len > 4 && parse_hex(msg + 4, len - 4, &ctrl)) {
			n = snfmt(reply, sizeof(reply), "error: vid [0xHEX]");
		} else {
			if (len > 4)
				pl_vpg_set_ctrl(ctrl);
			n = snfmt(reply, sizeof(reply), "vid ctrl=0x%08x status=0x%08x",
				  (unsigned int)pl_vpg_ctrl(),
				  (unsigned int)pl_vpg_status());
		}
	} else {
		n = snfmt(reply, sizeof(reply), "r5-%u #%u: ", core_id(), st->count);
		if (len > sizeof(reply) - n)
			len = sizeof(reply) - n;
		memcpy(reply + n, data, len);
		n += len;
	}
	if (rpmsg_send(LOCAL_ADDR, src, reply, n))
		trace("reply dropped, no Linux buffer\n");
}

int main(void)
{
	struct state st = { 0 };

	trace("RPU%u firmware up\n", core_id());
	rpmsg_init();
	if (rpmsg_announce("rpmsg-raw", LOCAL_ADDR))
		trace("name service announcement failed\n");
	trace("channel announced, addr 0x%x\n", LOCAL_ADDR);

	for (;;)
		rpmsg_poll(on_message, &st);
}
