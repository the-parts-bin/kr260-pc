#ifndef RPMSG_H
#define RPMSG_H

#include <stddef.h>
#include <stdint.h>

/*
 * Minimal RPMsg (virtio) device side for one channel pair per core.
 * vring0 carries R5 -> Linux messages, vring1 Linux -> R5.
 */
#define RPMSG_BUF_SIZE		512
#define RPMSG_HDR_SIZE		16
#define RPMSG_MAX_PAYLOAD	(RPMSG_BUF_SIZE - RPMSG_HDR_SIZE)
#define RPMSG_NS_ADDR		53

typedef void (*rpmsg_rx_cb)(uint32_t src, uint32_t dst, const void *data,
			    size_t len, void *ctx);

/* Waits until Linux has brought up the virtio device, then sets up vrings. */
void rpmsg_init(void);

/* Announces a channel to Linux. "rpmsg-raw" gives a /dev/rpmsgN there. */
int rpmsg_announce(const char *name, uint32_t addr);

/* Returns 0 on success, -1 if Linux has no free receive buffer. */
int rpmsg_send(uint32_t src, uint32_t dst, const void *data, size_t len);

/* Handles pending IPIs and incoming messages; returns the message count. */
int rpmsg_poll(rpmsg_rx_cb cb, void *ctx);

#endif
