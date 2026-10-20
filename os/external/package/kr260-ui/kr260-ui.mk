################################################################################
#
# kr260-ui
#
################################################################################

KR260_UI_VERSION = local
KR260_UI_SITE = $(BR2_EXTERNAL_KR260_PATH)/../../ui
KR260_UI_SITE_METHOD = local
KR260_UI_DEPENDENCIES = imgui sdl2 libgles
KR260_UI_CONF_OPTS = -DIMGUI_DIR=$(STAGING_DIR)/usr/src/imgui

$(eval $(cmake-package))
