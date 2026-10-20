#include <stddef.h>
#include "rsc_table.h"

char trace_buf[TRACE_BUF_SIZE];

__attribute__((section(".resource_table"), used))
volatile struct resource_table resource_table = {
	.ver = 1,
	.num = 2,
	.offset = {
		offsetof(struct resource_table, vdev),
		offsetof(struct resource_table, trace),
	},
	.vdev = {
		.type = RSC_VDEV,
		.id = VIRTIO_ID_RPMSG,
		.dfeatures = 1u << VIRTIO_RPMSG_F_NS,
		.num_of_vrings = 2,
		.vring = {
			/* Linux places these in the vdev0vring0/1 carveouts */
			{ FW_RSC_ADDR_ANY, VRING_ALIGN, VRING_NUM, 0, 0 },
			{ FW_RSC_ADDR_ANY, VRING_ALIGN, VRING_NUM, 0, 0 },
		},
	},
	.trace = {
		.type = RSC_TRACE,
		.da = (uint32_t)trace_buf,
		.len = TRACE_BUF_SIZE,
		.name = "r5_trace",
	},
};
