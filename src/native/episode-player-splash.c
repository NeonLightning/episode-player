#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/fb.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static volatile sig_atomic_t running = 1;
static void stop(int sig) { (void)sig; running = 0; }
static uint32_t rng = 0x91e10da5u;
static uint32_t random32(void) { rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return rng; }
static uint16_t gray565(unsigned v) { return (uint16_t)(((v >> 3) << 11) | ((v >> 2) << 5) | (v >> 3)); }
static void draw_no_signal(uint16_t *pixels, uint32_t width, uint32_t height) {
    static const struct { char c; uint8_t rows[7]; } font[] = {
        {'N',{17,25,21,19,17,17,17}}, {'O',{14,17,17,17,17,17,14}},
        {'S',{15,16,16,14,1,1,30}}, {'I',{14,4,4,4,4,4,14}},
        {'G',{14,17,16,23,17,17,15}}, {'A',{14,17,17,31,17,17,17}},
        {'L',{16,16,16,16,16,16,31}}, {' ',{0,0,0,0,0,0,0}}
    };
    const char *message = "NO SIGNAL";
    uint32_t scale = width / 54;
    if (scale > height / 9) scale = height / 9;
    if (scale < 1) scale = 1;
    uint32_t text_width = 53 * scale;
    uint32_t x0 = width > text_width ? (width - text_width) / 2 : 0;
    uint32_t y0 = height > 7 * scale ? (height - 7 * scale) / 2 : 0;
    for (size_t i = 0; message[i]; ++i) {
        const uint8_t *rows = font[0].rows;
        for (size_t j = 0; j < sizeof(font)/sizeof(font[0]); ++j)
            if (font[j].c == message[i]) { rows = font[j].rows; break; }
        uint32_t xbase = x0 + (uint32_t)i * 6 * scale;
        for (uint32_t row = 0; row < 7; ++row) {
            for (uint32_t col = 0; col < 5; ++col) {
                if (!(rows[row] & (1u << (4 - col))) || xbase + col*scale >= width || y0 + row*scale >= height) continue;
                for (uint32_t dy = 0; dy < scale && y0 + row*scale + dy < height; ++dy)
                    for (uint32_t dx = 0; dx < scale && xbase + col*scale + dx < width; ++dx)
                        pixels[(size_t)(y0 + row*scale + dy)*width + xbase + col*scale + dx] = gray565(224);
            }
        }
    }
}
static void nap_until(struct timespec *next) {
    next->tv_nsec += 66666667L;
    if (next->tv_nsec >= 1000000000L) { next->tv_sec++; next->tv_nsec -= 1000000000L; }
    while (running && clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, next, NULL) == EINTR) {}
}
int main(void) {
    signal(SIGTERM, stop); signal(SIGINT, stop); signal(SIGHUP, stop);
    int fd = open("/dev/fb0", O_RDWR | O_CLOEXEC);
    if (fd < 0) { perror("episode-player-splash: /dev/fb0"); return 1; }
    struct fb_var_screeninfo v;
    struct fb_fix_screeninfo f;
    if (ioctl(fd, FBIOGET_VSCREENINFO, &v) < 0 || ioctl(fd, FBIOGET_FSCREENINFO, &f) < 0) {
        perror("episode-player-splash: framebuffer info"); close(fd); return 1;
    }
    if (v.bits_per_pixel != 16 || f.line_length < v.xres * 2) {
        fprintf(stderr, "episode-player-splash: expected 16-bit RGB565 framebuffer\n"); close(fd); return 1;
    }
    size_t length = f.smem_len;
    uint8_t *fb = mmap(NULL, length, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (fb == MAP_FAILED) { perror("episode-player-splash: mmap"); close(fd); return 1; }
    const size_t count = (size_t)v.xres * v.yres;
    uint16_t *pixels = malloc(count * sizeof(*pixels));
    if (!pixels) { perror("episode-player-splash: malloc"); munmap(fb,length); close(fd); return 1; }

    mkdir("/run/episode-player", 0700);
    unlink("/run/episode-player/splash-stop");
    unlink("/run/episode-player/splash-stopped");
    FILE *marker = fopen("/run/episode-player/splash-running", "w");
    if (marker) { fprintf(marker, "%ld\n", (long)getpid()); fclose(marker); }
    struct timespec next, began; clock_gettime(CLOCK_MONOTONIC, &next); began = next;
    while (running && access("/run/episode-player/splash-stop", F_OK) != 0) {
        struct timespec now; clock_gettime(CLOCK_MONOTONIC, &now);
        int no_signal = access("/run/episode-player/no-signal", F_OK) == 0;
        if (!no_signal && now.tv_sec - began.tv_sec >= 45) break;
        for (size_t i = 0; i < count; ++i) {
            uint32_t r = random32();
            unsigned gray;
            if ((r & 15u) < 10u) gray = (r >> 8) & 63u;
            else if ((r & 15u) < 15u) gray = 64u + ((r >> 8) & 79u);
            else gray = 144u + ((r >> 8) & 95u);
            pixels[i] = gray565(gray);
        }
        if (no_signal) draw_no_signal(pixels, v.xres, v.yres);
        for (uint32_t y = 0; y < v.yres; ++y) {
            size_t offset = (size_t)(y + v.yoffset) * f.line_length + (size_t)v.xoffset * 2;
            memcpy(fb + offset, pixels + (size_t)y * v.xres, (size_t)v.xres * 2);
        }
        nap_until(&next);
    }
    free(pixels); munmap(fb, length); close(fd);
    unlink("/run/episode-player/splash-running");
    unlink("/run/episode-player/splash-stop");
    marker = fopen("/run/episode-player/splash-stopped", "w");
    if (marker) { fputs("stopped\n", marker); fclose(marker); }
    return 0;
}
