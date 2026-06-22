/*
 * hdmi-init — userspace инициализация HDMI pipeline на Zynq Mini Rev.B
 *
 * Через /dev/mem mmap'ит регистры VDMA (AXI VDMA, MM2S канал) и VTC
 * (Video Timing Controller), программирует их под фиксированный режим
 * 800x600@60 Гц RGB888 и запускает выгрузку фреймбуфера на HDMI.
 *
 * Адрес фреймбуфера и геометрия захардкожены под наш DTS:
 *   simple-framebuffer @ 0x1E000000, 800x600, stride 2400, format r8g8b8.
 *
 * Pipeline в FPGA:
 *   DDR(@FB) → VDMA(MM2S) → AXI4-Stream → v_axi4s_vid_out
 *           → rgb2dvi → TMDS pins → HDMI разъём
 *
 * Запускается S05hdmi-init из /etc/init.d сразу после монтирования rootfs.
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/mman.h>

/* ------------------------------------------------------------------ */
/* Hardware parameters                                                */
/* ------------------------------------------------------------------ */
#define PL_BASE          0x43C00000UL
#define PL_SIZE          0x00040000UL  /* 256K — VDMA + VTC region */

#define VDMA_OFFS        0x00010000UL  /* axi_vdma @ 0x43C10000 */
#define VTC_OFFS         0x00020000UL  /* v_tc     @ 0x43C20000 */

#define FB_ADDR          0x1E000000UL
#define FB_WIDTH         800
#define FB_HEIGHT        600
#define FB_BPP_BYTES     3             /* RGB888 packed */
#define FB_STRIDE        (FB_WIDTH * FB_BPP_BYTES)  /* 2400 */
#define FB_SIZE          (FB_STRIDE * FB_HEIGHT)    /* 1 440 000 */

/* ------------------------------------------------------------------ */
/* VDMA MM2S register offsets (xaxivdma_hw.h)                         */
/* ------------------------------------------------------------------ */
#define VDMA_MM2S_CR      0x00
#define VDMA_MM2S_SR      0x04
#define VDMA_PARKPTR      0x28
#define VDMA_MM2S_VSIZE   0x50  /* запись запускает transfer */
#define VDMA_MM2S_HSIZE   0x54
#define VDMA_MM2S_STRIDE  0x58
#define VDMA_MM2S_FRMBUF  0x5C

#define VDMA_CR_RUN_MASK    0x00000001
#define VDMA_CR_RESET_MASK  0x00000004
#define VDMA_SR_HALTED_MASK 0x00000001
#define VDMA_SR_ERR_MASK    0x00000FF0

/* ------------------------------------------------------------------ */
/* VTC register offsets (xvtc_hw.h)                                   */
/* ------------------------------------------------------------------ */
#define VTC_CTL       0x000
#define VTC_GTSTAT    0x064
#define VTC_GASIZE    0x060
#define VTC_GPOL      0x06C
#define VTC_GHSIZE    0x070
#define VTC_GVSIZE    0x074
#define VTC_GHSYNC    0x078
#define VTC_GVBHOFF   0x07C
#define VTC_GVSYNC    0x080
#define VTC_GVSHOFF   0x084

#define VTC_CTL_RESET   0x80000000
#define VTC_CTL_GE      0x00000004  /* Generator Enable */
#define VTC_CTL_RU      0x00000002  /* Register Update */
#define VTC_CTL_SW      0x00000001  /* Software Enable */

/* 800x600@60 (DMT) timings — те же что и в Vivado IP config */
#define HACTIVE   800
#define HTOTAL    1056
#define HSYNC_S   840
#define HSYNC_E   968
#define VACTIVE   600
#define VTOTAL    628
#define VSYNC_S   601
#define VSYNC_E   605

/* ------------------------------------------------------------------ */
static volatile uint32_t *pl_base = NULL;

static inline void reg_w(uint32_t offs, uint32_t val) {
    pl_base[offs >> 2] = val;
}
static inline uint32_t reg_r(uint32_t offs) {
    return pl_base[offs >> 2];
}

static void msleep(int ms) {
    usleep(ms * 1000);
}

static int vtc_init(int verbose) {
    uint32_t base = VTC_OFFS;

    /* Software reset */
    reg_w(base + VTC_CTL, VTC_CTL_RESET);
    msleep(5);
    reg_w(base + VTC_CTL, 0);
    msleep(5);

    /* Timing registers */
    reg_w(base + VTC_GASIZE,  ((uint32_t)VACTIVE << 16) | HACTIVE);
    /* Polarity: Active Video, HSync, VSync — все active high */
    reg_w(base + VTC_GPOL,    0x4 | 0x8 | 0x10 | 0x20 | 0x40);
    reg_w(base + VTC_GHSIZE,  HTOTAL);
    reg_w(base + VTC_GVSIZE,  VTOTAL);
    reg_w(base + VTC_GHSYNC,  ((uint32_t)HSYNC_E << 16) | HSYNC_S);
    reg_w(base + VTC_GVBHOFF, 0);
    reg_w(base + VTC_GVSYNC,  ((uint32_t)VSYNC_E << 16) | VSYNC_S);
    reg_w(base + VTC_GVSHOFF, 0);

    /* Включаем: SW + RU + GE */
    reg_w(base + VTC_CTL, VTC_CTL_SW | VTC_CTL_RU | VTC_CTL_GE);
    msleep(20);

    uint32_t ctl = reg_r(base + VTC_CTL);
    if (verbose)
        fprintf(stderr, "  VTC CTL=0x%08x GTSTAT=0x%08x\n",
                ctl, reg_r(base + VTC_GTSTAT));
    if ((ctl & (VTC_CTL_SW | VTC_CTL_GE)) != (VTC_CTL_SW | VTC_CTL_GE)) {
        fprintf(stderr, "hdmi-init: VTC enable failed (CTL=0x%08x)\n", ctl);
        return -1;
    }
    return 0;
}

static int vdma_mm2s_start(uint32_t fb_addr, int verbose) {
    uint32_t base = VDMA_OFFS;

    /* Reset MM2S */
    reg_w(base + VDMA_MM2S_CR, VDMA_CR_RESET_MASK);
    for (int i = 0; i < 50; i++) {
        if ((reg_r(base + VDMA_MM2S_CR) & VDMA_CR_RESET_MASK) == 0) break;
        msleep(5);
    }
    if (reg_r(base + VDMA_MM2S_CR) & VDMA_CR_RESET_MASK) {
        fprintf(stderr, "hdmi-init: VDMA reset hung\n");
        return -1;
    }

    /* Park pointer = 0 для read и write кадров */
    reg_w(base + VDMA_PARKPTR,     0);

    /* Указатель фреймбуфера + stride/HSize */
    reg_w(base + VDMA_MM2S_FRMBUF, fb_addr);
    reg_w(base + VDMA_MM2S_STRIDE, FB_STRIDE);
    reg_w(base + VDMA_MM2S_HSIZE,  FB_STRIDE);  /* HSize в байтах = stride */

    /* RUN */
    reg_w(base + VDMA_MM2S_CR, VDMA_CR_RUN_MASK);
    msleep(5);

    /* VSize — TRIGGER: после записи начинается transfer */
    reg_w(base + VDMA_MM2S_VSIZE, FB_HEIGHT);
    msleep(20);

    uint32_t sr = reg_r(base + VDMA_MM2S_SR);
    if (verbose)
        fprintf(stderr, "  VDMA CR=0x%08x SR=0x%08x\n",
                reg_r(base + VDMA_MM2S_CR), sr);
    if (sr & VDMA_SR_HALTED_MASK) {
        fprintf(stderr, "hdmi-init: VDMA halted (SR=0x%08x)\n", sr);
        return -1;
    }
    if (sr & VDMA_SR_ERR_MASK) {
        fprintf(stderr, "hdmi-init: VDMA errors (SR=0x%08x)\n", sr);
        return -1;
    }
    return 0;
}

/* Очистка фреймбуфера: можем замапить /dev/mem на FB_ADDR и записать 0
 * (или серый паттерн — для отличия от случая "Linux не загрузил FB drv"). */
static int fb_clear(uint32_t fb_addr, uint8_t r, uint8_t g, uint8_t b) {
    int fd = open("/dev/mem", O_RDWR | O_SYNC);
    if (fd < 0) {
        perror("open /dev/mem");
        return -1;
    }
    void *fb = mmap(NULL, FB_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED,
                    fd, fb_addr);
    if (fb == MAP_FAILED) {
        perror("mmap fb");
        close(fd);
        return -1;
    }
    uint8_t *p = (uint8_t *)fb;
    /* DRM_FORMAT_RGB888 — в памяти порядок [B, G, R]
     * (LSB-byte is B, then G, then R in the 24-bit pixel word). */
    for (size_t i = 0; i < FB_SIZE; i += 3) {
        p[i + 0] = b;
        p[i + 1] = g;
        p[i + 2] = r;
    }
    msync(fb, FB_SIZE, MS_SYNC);
    munmap(fb, FB_SIZE);
    close(fd);
    return 0;
}

int main(int argc, char *argv[]) {
    int verbose = 0;
    int do_clear = 1;
    uint8_t bg_r = 0, bg_g = 0, bg_b = 0;
    uint32_t fb_addr = FB_ADDR;

    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-v")) verbose = 1;
        else if (!strcmp(argv[i], "--no-clear")) do_clear = 0;
        else if (!strcmp(argv[i], "--fb") && i + 1 < argc) {
            fb_addr = (uint32_t)strtoul(argv[++i], NULL, 0);
        } else if (!strcmp(argv[i], "-h") || !strcmp(argv[i], "--help")) {
            printf("Usage: %s [-v] [--no-clear] [--fb 0xADDR]\n", argv[0]);
            return 0;
        }
    }

    if (verbose) {
        fprintf(stderr, "hdmi-init: PL @ 0x%08lx, FB @ 0x%08x (%dx%d)\n",
                PL_BASE, fb_addr, FB_WIDTH, FB_HEIGHT);
    }

    int fd = open("/dev/mem", O_RDWR | O_SYNC);
    if (fd < 0) { perror("open /dev/mem"); return 1; }

    pl_base = mmap(NULL, PL_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED,
                   fd, PL_BASE);
    if (pl_base == MAP_FAILED) {
        perror("mmap PL");
        close(fd);
        return 1;
    }

    if (do_clear) {
        if (verbose) fprintf(stderr, "  clearing FB to RGB(%u,%u,%u)\n",
                             bg_r, bg_g, bg_b);
        if (fb_clear(fb_addr, bg_r, bg_g, bg_b) != 0) {
            fprintf(stderr, "hdmi-init: FB clear failed\n");
        }
    }

    if (vtc_init(verbose) != 0) goto fail;
    if (vdma_mm2s_start(fb_addr, verbose) != 0) goto fail;

    if (verbose) fprintf(stderr, "hdmi-init: OK\n");
    munmap((void *)pl_base, PL_SIZE);
    close(fd);
    return 0;

fail:
    munmap((void *)pl_base, PL_SIZE);
    close(fd);
    return 1;
}
