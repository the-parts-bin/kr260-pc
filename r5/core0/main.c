/*
 * RPU0 firmware: announces an "rpmsg-raw" channel (a /dev/rpmsgN on Linux)
 * and answers its commands. The LEDs on the PL's GPIO are pc-run's (its disk
 * lights): this core leaves them alone.
 *
 * Commands (e.g. "r5msg 0 'pl'" on Linux):
 *   pl on    start using the PL
 *   pl off   stop using the PL (send before unloading the bitstream)
 *   pl       report the PL counter
 *   other    echoed back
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

static int is_cmd(const void *data, size_t len, const char *cmd)
{
	size_t n = strlen(cmd);

	return len == n && memcmp(data, cmd, n) == 0;
}

static void on_message(uint32_t src, uint32_t dst, const void *data,
		       size_t len, void *ctx)
{
	struct state *st = ctx;
	char reply[RPMSG_MAX_PAYLOAD];
	int n;

	(void)dst;
	st->count++;

	if (is_cmd(data, len, "pl on")) {
		st->pl_on = 1;
		trace("PL enabled\n");
		n = snfmt(reply, sizeof(reply), "pl on");
	} else if (is_cmd(data, len, "pl off")) {
		st->pl_on = 0;
		trace("PL disabled\n");
		n = snfmt(reply, sizeof(reply), "pl off");
	} else if (is_cmd(data, len, "pl")) {
		if (st->pl_on)
			n = snfmt(reply, sizeof(reply), "pl on, counter %u",
				  (unsigned int)pl_counter());
		else
			n = snfmt(reply, sizeof(reply), "pl off");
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
