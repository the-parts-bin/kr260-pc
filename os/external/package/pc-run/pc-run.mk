################################################################################
#
# pc-run
#
################################################################################

PC_RUN_VERSION = local
PC_RUN_SITE = $(BR2_EXTERNAL_KR260_PATH)/../../sw/pc-run
PC_RUN_SITE_METHOD = local
PC_RUN_LICENSE = GPL-3.0-or-later

# The sources are copied with whatever a host build (make, make test) left
# next to them
define PC_RUN_BUILD_CMDS
	$(TARGET_MAKE_ENV) $(MAKE) -C $(@D) clean
	$(TARGET_MAKE_ENV) $(MAKE) -C $(@D) CXX="$(TARGET_CXX)" \
		CXXFLAGS="$(TARGET_CXXFLAGS)" LDFLAGS="$(TARGET_LDFLAGS)" pc-run
endef

define PC_RUN_INSTALL_TARGET_CMDS
	$(TARGET_MAKE_ENV) $(MAKE) -C $(@D) DESTDIR=$(TARGET_DIR) install
endef

$(eval $(generic-package))
