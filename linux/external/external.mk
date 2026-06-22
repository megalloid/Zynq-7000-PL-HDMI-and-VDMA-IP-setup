include $(sort $(wildcard $(BR2_EXTERNAL_ZYNQ_MINI_HDMI_PATH)/package/*/*.mk))

# Хук: регистрируем нашу DTS в arch/arm/dts/Makefile U-Boot.
# Запись должна идти ДО target `dtbs:` (около строки 1453), поэтому
# вставляем сразу после первой строки заголовка.
define ZYNQ_MINI_HDMI_UBOOT_REGISTER_DTS
	if ! grep -q 'zynq-mini-revb.dtb' $(@D)/arch/arm/dts/Makefile; then \
		sed -i '1a dtb-$$(CONFIG_ARCH_ZYNQ) += zynq-mini-revb.dtb' $(@D)/arch/arm/dts/Makefile; \
	fi
endef
UBOOT_PRE_BUILD_HOOKS += ZYNQ_MINI_HDMI_UBOOT_REGISTER_DTS

# Кладём ps7_init_gpl.c/h из Vivado XSA в board/xilinx/zynq/$(DEVICE_TREE)/
# U-Boot Makefile сам подберёт его и слинкует в SPL и proper.
# Без этого SPL берёт fallback ps7_init для ZC702 и виснет на DRAM init.
ZYNQ_MINI_PS7_DIR := $(BR2_EXTERNAL_ZYNQ_MINI_HDMI_PATH)/../../fpga/xsa_extracted
define ZYNQ_MINI_HDMI_UBOOT_INSTALL_PS7_INIT
	if [ -f $(ZYNQ_MINI_PS7_DIR)/ps7_init_gpl.c ] && [ -f $(ZYNQ_MINI_PS7_DIR)/ps7_init_gpl.h ]; then \
		mkdir -p $(@D)/board/xilinx/zynq/zynq-mini-revb; \
		cp -f $(ZYNQ_MINI_PS7_DIR)/ps7_init_gpl.c $(@D)/board/xilinx/zynq/zynq-mini-revb/; \
		cp -f $(ZYNQ_MINI_PS7_DIR)/ps7_init_gpl.h $(@D)/board/xilinx/zynq/zynq-mini-revb/; \
		echo "INFO: ps7_init_gpl установлен в board/xilinx/zynq/zynq-mini-revb/"; \
	else \
		echo "WARN: $(ZYNQ_MINI_PS7_DIR)/ps7_init_gpl.* не найдены — SPL будет использовать ZC702 ps7_init"; \
	fi
endef
UBOOT_PRE_BUILD_HOOKS += ZYNQ_MINI_HDMI_UBOOT_INSTALL_PS7_INIT

