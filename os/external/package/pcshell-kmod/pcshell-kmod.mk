################################################################################
#
# pcshell-kmod
#
################################################################################

PCSHELL_KMOD_VERSION = local
PCSHELL_KMOD_SITE = $(BR2_EXTERNAL_KR260_PATH)/../../sw/kmod
PCSHELL_KMOD_SITE_METHOD = local
PCSHELL_KMOD_LICENSE = GPL-2.0-only

$(eval $(kernel-module))
$(eval $(generic-package))
