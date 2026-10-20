#ifndef RSC_TABLE_H
#define RSC_TABLE_H

#include <stdint.h>

/*
 * remoteproc resource table (see linux/remoteproc.h). Linux reads it from
 * the ELF's .resource_table section, fills in the vring addresses and copies
 * it back into TCM before starting the core, then updates vdev.status as the
 * virtio device comes up.
 */
#define RSC_TRACE		2
#define RSC_VDEV		3
#define VIRTIO_ID_RPMSG		7
#define VIRTIO_RPMSG_F_NS	0
#define VIRTIO_CONFIG_S_DRIVER_OK 4
#define FW_RSC_ADDR_ANY		0xffffffffu

#define VRING_NUM		256
#define VRING_ALIGN		0x1000
#define TRACE_BUF_SIZE		0x2000

struct fw_rsc_vdev_vring {
	uint32_t da;
	uint32_t align;
	uint32_t num;
	uint32_t notifyid;
	uint32_t pa;
} __attribute__((packed));

struct fw_rsc_vdev {
	uint32_t type;
	uint32_t id;
	uint32_t notifyid;
	uint32_t dfeatures;
	uint32_t gfeatures;
	uint32_t config_len;
	uint8_t status;
	uint8_t num_of_vrings;
	uint8_t reserved[2];
	struct fw_rsc_vdev_vring vring[2];
} __attribute__((packed));

struct fw_rsc_trace {
	uint32_t type;
	uint32_t da;
	uint32_t len;
	uint32_t reserved;
	uint8_t name[32];
} __attribute__((packed));

struct resource_table {
	uint32_t ver;
	uint32_t num;
	uint32_t reserved[2];
	uint32_t offset[2];
	struct fw_rsc_vdev vdev;
	struct fw_rsc_trace trace;
} __attribute__((packed));

extern volatile struct resource_table resource_table;
extern char trace_buf[TRACE_BUF_SIZE];

#endif
