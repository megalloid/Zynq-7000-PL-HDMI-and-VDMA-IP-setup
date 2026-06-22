################################################################################
#
# hdmi-init — userspace VDMA/VTC bring-up для Zynq Mini Rev.B HDMI
#
################################################################################

HDMI_INIT_VERSION = 1.0
HDMI_INIT_SITE = $(BR2_EXTERNAL_ZYNQ_MINI_HDMI_PATH)/package/hdmi-init/src
HDMI_INIT_SITE_METHOD = local
HDMI_INIT_LICENSE = MIT
HDMI_INIT_LICENSE_FILES =

define HDMI_INIT_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) -Wall -Wextra -O2 \
		$(@D)/hdmi-init.c -o $(@D)/hdmi-init
endef

define HDMI_INIT_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/hdmi-init \
		$(TARGET_DIR)/usr/bin/hdmi-init
endef

$(eval $(generic-package))
