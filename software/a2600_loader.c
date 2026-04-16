// ============================================================================
// Atari2600 ROM loader for the RetroDE DE25 Atari core
// ============================================================================
// Usage: sudo ./a2600_loader <rom.bin|rom.a26|rom.f8|...> [--pal] [--decomb]
//                           [--superchip] [--bs=<hex>] [--scale=integer|fit|full]
//                           [--vivid=on|off] [--reset] [--stop] [--status]
//
// Build:
//   aarch64-linux-gnu-gcc -O2 -static -o a2600_loader software/a2600_loader.c
//
// The loader mirrors the existing GB/NES flow:
//   1. assert reset / clear rom_loaded
//   2. write ROM bytes into the HPS bridge ROM window
//   3. set rom_loaded
//   4. release reset
// ============================================================================

#include <ctype.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define dmb() __asm__ volatile("dmb oshst" ::: "memory")

#define HPS2FPGA_BASE    0x40000000
#define BRIDGE_SPAN      0x200000

#define CORE_ID_OFF      0x000
#define ABI_VERSION_OFF  0x004
#define CORE_STATUS_OFF  0x008
#define CORE_CAPS_OFF    0x00C
#define CORE_CTRL_OFF    0x010
#define CFG0_OFF         0x020
#define ROM_SIZE_CFG_OFF 0x024
#define INPUT_P1_OFF     0x040
#define INPUT_P2_OFF     0x044
#define DIAG_ROM_SIZE_OFF 0x060
#define DIAG_ROM_ADDR_OFF 0x064
#define DIAG_VIDEO_OFF    0x068
#define DIAG_FLAGS_OFF    0x06C
#define ROM_WINDOW_OFF   0x100000
#define ROM_WINDOW_MAX   (64U * 1024U)

#define CORE_CTRL_RESET      (1u << 0)
#define CORE_CTRL_ROM_LOADED (1u << 1)

#define CFG0_PAL_SHIFT        0
#define CFG0_DECOMB_SHIFT     1
#define CFG0_COLOR_SHIFT      2
#define CFG0_DIFFICULTY_SHIFT 3
#define CFG0_SWAP_SHIFT       5
#define CFG0_PTYPE_SHIFT      6
#define CFG0_SUPERCHIP_SHIFT  8
#define CFG0_FORCE_BS_SHIFT   9
#define CFG0_SCALE_SHIFT      13
#define CFG0_GAMMA_SHIFT      15

static uint32_t build_cfg0(int pal, int decomb, int superchip, int force_bs,
                           int scale_mode, int gamma_en)
{
    uint32_t cfg = 0;
    cfg |= (pal ? 1u : 0u) << CFG0_PAL_SHIFT;
    cfg |= (decomb ? 1u : 0u) << CFG0_DECOMB_SHIFT;
    cfg |= 1u << CFG0_COLOR_SHIFT;           // default to color mode
    cfg |= 3u << CFG0_DIFFICULTY_SHIFT;      // default both difficulty switches high
    cfg |= (superchip ? 1u : 0u) << CFG0_SUPERCHIP_SHIFT;
    cfg |= ((uint32_t)(force_bs & 0xF)) << CFG0_FORCE_BS_SHIFT;
    cfg |= ((uint32_t)(scale_mode & 0x3)) << CFG0_SCALE_SHIFT;
    cfg |= (gamma_en ? 1u : 0u) << CFG0_GAMMA_SHIFT;
    return cfg;
}

static void push_rom_data(volatile uint8_t *base, uint32_t window_off,
                          const uint8_t *buf, uint32_t len)
{
    volatile uint32_t *dst = (volatile uint32_t *)(base + window_off);
    uint32_t words = (len + 3) / 4;

    for (uint32_t i = 0; i < words; i++) {
        uint32_t word = 0;
        uint32_t remaining = len - i * 4;
        uint32_t chunk = (remaining >= 4) ? 4 : remaining;
        memcpy(&word, buf + i * 4, chunk);
        dst[i] = word;
    }
}

static int parse_force_bs(const char *arg)
{
    if (!arg || !*arg) return -1;
    char *end = NULL;
    long v = strtol(arg, &end, 16);
    if (*end != '\0' || v < 0 || v > 15) return -1;
    return (int)v;
}

static int detect_force_bs_from_ext(const char *path)
{
    const char *dot = strrchr(path, '.');
    if (!dot || !dot[1]) return 0;

    char ext[8];
    size_t i = 0;
    dot++;
    while (dot[i] && i < sizeof(ext) - 1) {
        ext[i] = (char)toupper((unsigned char)dot[i]);
        i++;
    }
    ext[i] = '\0';

    if (!strcmp(ext, "F8")) return 1;
    if (!strcmp(ext, "F6")) return 2;
    if (!strcmp(ext, "FE")) return 3;
    if (!strcmp(ext, "E0")) return 4;
    if (!strcmp(ext, "3F")) return 5;
    if (!strcmp(ext, "F4")) return 6;
    if (!strcmp(ext, "P2")) return 7;
    if (!strcmp(ext, "FA")) return 8;
    if (!strcmp(ext, "CV")) return 9;
    if (!strcmp(ext, "UA")) return 11;
    if (!strcmp(ext, "E7")) return 12;
    if (!strcmp(ext, "F0")) return 13;
    if (!strcmp(ext, "32")) return 14;
    return 0;
}

int main(int argc, char **argv)
{
    const char *rom_path = NULL;
    int pal = 0;
    int decomb = 0;
    int superchip = 0;
    int force_bs = -1;
    int scale_mode = 0;  // 0=integer (default), 1=fit, 2=full
    int gamma_en = 0;    // default OFF — palette is already sRGB-encoded
    int reset_only = 0;
    int stop_only = 0;
    int status_only = 0;

    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--pal"))
            pal = 1;
        else if (!strcmp(argv[i], "--decomb"))
            decomb = 1;
        else if (!strcmp(argv[i], "--superchip"))
            superchip = 1;
        else if (!strcmp(argv[i], "--reset"))
            reset_only = 1;
        else if (!strcmp(argv[i], "--stop"))
            stop_only = 1;
        else if (!strcmp(argv[i], "--status"))
            status_only = 1;
        else if (!strncmp(argv[i], "--bs=", 5))
            force_bs = parse_force_bs(argv[i] + 5);
        else if (!strncmp(argv[i], "--scale=", 8)) {
            const char *s = argv[i] + 8;
            if (!strcmp(s, "integer"))    scale_mode = 0;
            else if (!strcmp(s, "fit"))   scale_mode = 1;
            else if (!strcmp(s, "full"))  scale_mode = 2;
            else {
                fprintf(stderr, "Unknown scale mode '%s' (use integer, fit, or full)\n", s);
                return 1;
            }
        } else if (!strncmp(argv[i], "--vivid=", 8)) {
            const char *g = argv[i] + 8;
            if (!strcmp(g, "on"))        gamma_en = 1;
            else if (!strcmp(g, "off"))  gamma_en = 0;
            else {
                fprintf(stderr, "Unknown vivid setting '%s' (use on or off)\n", g);
                return 1;
            }
        } else if (!strncmp(argv[i], "--gamma=", 8)) {
            // backward compat alias for --vivid
            const char *g = argv[i] + 8;
            if (!strcmp(g, "on"))        gamma_en = 1;
            else if (!strcmp(g, "off"))  gamma_en = 0;
            else {
                fprintf(stderr, "Unknown vivid setting '%s' (use on or off)\n", g);
                return 1;
            }
        } else
            rom_path = argv[i];
    }

    if (force_bs < -1) {
        fprintf(stderr, "Invalid --bs value\n");
        return 1;
    }

    if (!rom_path && !reset_only && !stop_only && !status_only) {
        fprintf(stderr,
                "Usage: %s <rom> [--pal] [--decomb] [--superchip] [--bs=<hex>]\n"
                "              [--scale=integer|fit|full] [--vivid=on|off]\n"
                "              [--reset] [--stop] [--status]\n",
                argv[0]);
        return 1;
    }

    int fd = open("/dev/mem", O_RDWR | O_SYNC);
    if (fd < 0) {
        perror("open /dev/mem");
        return 1;
    }

    volatile uint8_t *base = (volatile uint8_t *)mmap(NULL, BRIDGE_SPAN,
        PROT_READ | PROT_WRITE, MAP_SHARED, fd, HPS2FPGA_BASE);
    if (base == MAP_FAILED) {
        perror("mmap");
        close(fd);
        return 1;
    }

    volatile uint32_t *core_ctrl = (volatile uint32_t *)(base + CORE_CTRL_OFF);
    volatile uint32_t *cfg0_reg  = (volatile uint32_t *)(base + CFG0_OFF);
    volatile uint32_t *rom_size_cfg_reg = (volatile uint32_t *)(base + ROM_SIZE_CFG_OFF);

    if (status_only) {
        uint32_t id = *(volatile uint32_t *)(base + CORE_ID_OFF);
        uint32_t ver = *(volatile uint32_t *)(base + ABI_VERSION_OFF);
        uint32_t cs = *(volatile uint32_t *)(base + CORE_STATUS_OFF);
        uint32_t caps = *(volatile uint32_t *)(base + CORE_CAPS_OFF);
        uint32_t cfg = *cfg0_reg;
        uint32_t rom_size = *(volatile uint32_t *)(base + DIAG_ROM_SIZE_OFF);
        uint32_t rom_addr = *(volatile uint32_t *)(base + DIAG_ROM_ADDR_OFF);
        uint32_t video = *(volatile uint32_t *)(base + DIAG_VIDEO_OFF);
        uint32_t flags = *(volatile uint32_t *)(base + DIAG_FLAGS_OFF);

        printf("CORE_ID:     0x%08X (%.4s)\n", id, (char *)&id);
        printf("ABI_VERSION: 0x%04X\n", ver & 0xFFFF);
        printf("CORE_STATUS: 0x%08X\n", cs);
        printf("  core_ready:  %d\n", (cs >> 0) & 1);
        printf("  core_paused: %d\n", (cs >> 1) & 1);
        printf("  rom_loaded:  %d\n", (cs >> 2) & 1);
        printf("CORE_CAPS:   0x%08X\n", caps);
        printf("CFG0:        0x%08X\n", cfg);
        printf("ROM size dbg: %u bytes\n", rom_size & 0x1FFFF);
        printf("ROM addr dbg: 0x%04X\n", rom_addr & 0xFFFF);
        printf("VIDEO dbg:    0x%08X\n", video);
        printf("FLAGS dbg:    0x%08X\n", flags);

        munmap((void *)base, BRIDGE_SPAN);
        close(fd);
        return 0;
    }

    if (stop_only) {
        *core_ctrl = CORE_CTRL_RESET;
        dmb();
        printf("Atari core stopped.\n");
        munmap((void *)base, BRIDGE_SPAN);
        close(fd);
        return 0;
    }

    if (reset_only) {
        *core_ctrl = CORE_CTRL_RESET;
        dmb();
        usleep(1000);
        *core_ctrl = CORE_CTRL_ROM_LOADED;
        dmb();
        usleep(1000);
        *core_ctrl = CORE_CTRL_ROM_LOADED;
        dmb();
        printf("Atari core reset.\n");
        munmap((void *)base, BRIDGE_SPAN);
        close(fd);
        return 0;
    }

    if (force_bs == -1)
        force_bs = detect_force_bs_from_ext(rom_path);

    struct stat st;
    if (stat(rom_path, &st) != 0) {
        perror("stat");
        munmap((void *)base, BRIDGE_SPAN);
        close(fd);
        return 1;
    }

    if (st.st_size <= 0 || st.st_size > ROM_WINDOW_MAX) {
        fprintf(stderr, "ROM size %lld invalid (max %u bytes)\n",
                (long long)st.st_size, ROM_WINDOW_MAX);
        munmap((void *)base, BRIDGE_SPAN);
        close(fd);
        return 1;
    }

    FILE *f = fopen(rom_path, "rb");
    if (!f) {
        perror("fopen");
        munmap((void *)base, BRIDGE_SPAN);
        close(fd);
        return 1;
    }

    uint8_t *rom = (uint8_t *)malloc((size_t)st.st_size);
    if (!rom) {
        fprintf(stderr, "malloc failed\n");
        fclose(f);
        munmap((void *)base, BRIDGE_SPAN);
        close(fd);
        return 1;
    }

    if (fread(rom, 1, (size_t)st.st_size, f) != (size_t)st.st_size) {
        perror("fread");
        free(rom);
        fclose(f);
        munmap((void *)base, BRIDGE_SPAN);
        close(fd);
        return 1;
    }
    fclose(f);

    uint32_t cfg0 = build_cfg0(pal, decomb, superchip, force_bs, scale_mode,
                               gamma_en);

    static const char *scale_names[] = {"integer", "fit", "full"};
    printf("Loading Atari2600 ROM: %s\n", rom_path);
    printf("ROM size: %lld bytes\n", (long long)st.st_size);
    printf("CFG0: 0x%08X (pal=%d decomb=%d superchip=%d force_bs=%d scale=%s vivid=%s)\n",
           cfg0, pal, decomb, superchip, force_bs, scale_names[scale_mode],
           gamma_en ? "on" : "off");

    *core_ctrl = CORE_CTRL_RESET;
    *cfg0_reg = cfg0;
    *rom_size_cfg_reg = 0;
    *(volatile uint32_t *)(base + INPUT_P1_OFF) = 0;
    *(volatile uint32_t *)(base + INPUT_P2_OFF) = 0;
    dmb();
    usleep(1000);

    push_rom_data(base, ROM_WINDOW_OFF, rom, (uint32_t)st.st_size);
    *rom_size_cfg_reg = (uint32_t)st.st_size;
    dmb();
    usleep(1000);

    *core_ctrl = CORE_CTRL_RESET | CORE_CTRL_ROM_LOADED;
    dmb();
    usleep(1000);

    *core_ctrl = CORE_CTRL_ROM_LOADED;
    dmb();
    usleep(1000);

    {
        uint32_t cs = *(volatile uint32_t *)(base + CORE_STATUS_OFF);
        uint32_t rom_size = *(volatile uint32_t *)(base + DIAG_ROM_SIZE_OFF);
        printf("CORE_STATUS: 0x%08X\n", cs);
        printf("ROM size dbg: %u bytes\n", rom_size & 0x1FFFF);
    }

    free(rom);
    munmap((void *)base, BRIDGE_SPAN);
    close(fd);
    return 0;
}
