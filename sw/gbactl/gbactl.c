// gbactl - Linux front-end for the ZU15 PL GBA core.
//
//  * game list (menu layer drawn by the PS into the PL: 640x360, 8-bit palette, 2x scaled to 720p)
//  * loads a ROM into the reserved PS-DDR window the PL reads through S_AXI_HP0
//  * loads the BIOS (gba_bios.bin next to the ROM, else the open-source BIOS in the core)
//  * loads/stores the battery save (.sav next to the ROM)
//  * reads USB game pads through evdev
//
// Pad: in the list   UP/DOWN select, L/R page, A start, SELECT or HOME settings
//      (output 1280x720 / 1280x800, picture, smoothing, fan, language)
//      in game        HOME, or SELECT+START held for 1 s -> in-game menu (game paused)
//      in-game menu   UP/DOWN, A choose, B resume
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define CTRL_BASE 0xA0000000UL
#define CTRL_SIZE 0x100000UL
#define ROM_BASE  0x60000000UL
#define ROM_SIZE  0x02000000UL

// register offsets (see rtl/top.sv)
#define R_ID        0x000
#define R_STATUS    0x00C
#define R_GBA_CTRL  0x100
#define R_MAXPAK    0x104
#define R_KEYS      0x108
#define R_ROMBASE   0x10C
#define R_BIOS_ADDR 0x114
#define R_BIOS_DATA 0x118
#define R_RTC       0x120
#define R_GBA_STAT  0x130
#define R_DBG_PC    0x134
#define R_ROM_READS 0x138
#define R_FRAMES    0x140
#define R_FRONT     0x150     // [2:0] state 1 list 2 game 3 paused, [4] busy, [5] pad connected
#define R_FAN_MODE  0x154     // 0 auto, 1 always on, 2 off (forced on above 75 degC)
#define R_BOARD     0x160     // [15:0] SYSMON temperature, [16] fan on, [17] valid, [19:18] PL keys
#define R_VID_POS   0x168     // [10:0] x0, [26:16] y0 of the GBA picture in the 1280x720 frame
#define R_VID_SIZE  0x16C     // [10:0] width, [26:16] height
#define R_VID_KX    0x170     // source pixels per output pixel, 16.16
#define R_VID_KY    0x174
#define R_VID_OFFX  0x178     // source offset, 16.16
#define R_VID_OFFY  0x17C
#define R_VID_IK    0x180     // [15:0] 2^24/kx, [31:16] 2^24/ky (for the smoothing weights)
#define R_VID_SMOOTH 0x184    // [0] sharp bilinear filtering
#define R_VID_MODE  0x188     // [0] 1280x800 output; a change re-runs the HDMI clock bring-up
#define R_PALETTE   0x400     // 256 x 0x00RRGGBB
#define SAVE_WIN    0x80000   // 128 KB save memory
#define MENU_WIN    0xC0000   // 640x360 bytes

// GBA_CTRL bits
#define C_ON        (1u << 0)
#define C_FFWD      (1u << 1)
#define C_FLASH1M   (1u << 2)
#define C_SRAMQ     (1u << 3)
#define C_REMAP     (1u << 4)
#define C_GPIO      (1u << 5)
#define C_SPRITE    (1u << 6)
#define C_SAVECLR   (1u << 16)
#define C_RTCNEW    (1u << 17)
#define C_PAUSE     (1u << 18)
#define C_TESTPAT   (1u << 24)
#define C_DVI       (1u << 25)
#define C_MENU      (1u << 26)
#define C_OVERLAY   (1u << 27)
#define C_VOL_SH    28

// GBA key bits (+ front-end only bits)
enum { K_A, K_B, K_SEL, K_START, K_RIGHT, K_LEFT, K_UP, K_DOWN, K_R, K_L, K_HOME };
#define B(k) (1u << (k))

static volatile uint32_t *regs;
static volatile uint8_t *rom;
static volatile int quit;
static int keytest;

static void wr(uint32_t off, uint32_t v) { regs[off / 4] = v; }
static uint32_t rd(uint32_t off) { return regs[off / 4]; }

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }

// ------------------------------------------------------------------ control register
static uint32_t game_bits;      // quirk bits of the loaded game
static int core_on, paused, menu_on, overlay, ffwd, volume = 0, dvi;

static int fe_state = 1, fe_busy, fan_mode;
static int lang;                       // 0 = Chinese, 1 = English; kept in gba/lang.txt
#define L(zh, en) (lang ? (en) : (zh))
#define LANG_FILE "/mnt/sd/gba/lang.txt"

static void lang_load(void)
{
  FILE *f = fopen(LANG_FILE, "r");
  char b[8] = "";
  if (f) { if (fgets(b, sizeof b, f)) lang = !strncmp(b, "en", 2); fclose(f); }
}

static void lang_store(void)
{
  FILE *f = fopen(LANG_FILE, "w");
  if (f) { fputs(lang ? "en\n" : "zh\n", f); fclose(f); sync(); }
}

// output mode (gba/output.txt), picture scaling (gba/scale.txt), smoothing (gba/smooth.txt)
#define OUTPUT_FILE "/mnt/sd/gba/output.txt"
#define SCALE_FILE  "/mnt/sd/gba/scale.txt"
#define SMOOTH_FILE "/mnt/sd/gba/smooth.txt"
#define SWAPAB_FILE "/mnt/sd/gba/swapab.txt"
#define NSCALE 4
static int out800;                                  // 0 = 1280x720 (16:9), 1 = 1280x800 (16:10)
static int scale_mode = 1;
static int smooth = 1;                              // sharp bilinear: blend only the boundary pixels
static int swap_ab;                                 // swap GBA A and B on every pad (menus included)
static const char *out_names[2] = {"1280×720 16:9", "1280×800 16:10"};
static const char *scale_names[2][NSCALE] = {
  {"原比例 4×", "等比全屏", "拉伸全屏", "填充裁边"},
  {"Sharp 4×", "Fit", "Stretch", "Fill (crop)"}};
static const struct { int x0, y0, w, h, kx, ky, offx, offy; } scale_set[2][NSCALE] = {
  { // 1280x720
    {160, 40, 960, 640, 16384, 16384, 0, 0},        // integer 4x, 960x640 centred
    {100, 0, 1080, 720, 14564, 14564, 0, 0},        // 4.5x keeping 3:2, full height
    {0, 0, 1280, 720, 12288, 14564, 0, 0},          // whole frame, aspect ignored
    {0, 0, 1280, 720, 12288, 12288, 0, 819200},     // 5.33x keeping 3:2, 12.5 lines cut top and bottom
  }, { // 1280x800
    {160, 80, 960, 640, 16384, 16384, 0, 0},        // integer 4x
    {40, 0, 1200, 800, 13108, 13108, 0, 0},         // integer 5x, full height
    {0, 0, 1280, 800, 12288, 13108, 0, 0},          // whole frame
    {0, 0, 1280, 800, 12288, 12288, 0, 327680},     // 5.33x, 5 lines cut top and bottom
  }};

static void scale_apply(void)
{
  const typeof(scale_set[0][0]) *m = &scale_set[out800][scale_mode];
  wr(R_VID_POS, (uint32_t)m->x0 | (uint32_t)m->y0 << 16);
  wr(R_VID_SIZE, (uint32_t)m->w | (uint32_t)m->h << 16);
  wr(R_VID_KX, m->kx);
  wr(R_VID_KY, m->ky);
  wr(R_VID_OFFX, m->offx);
  wr(R_VID_OFFY, m->offy);
  wr(R_VID_IK, (uint32_t)((1u << 24) + m->kx / 2) / m->kx | (uint32_t)(((1u << 24) + m->ky / 2) / m->ky) << 16);
  wr(R_VID_SMOOTH, smooth);
}

// switching the output re-programs the clock chip: the screen is dark for about a second
static void output_apply(void) { wr(R_VID_MODE, out800); scale_apply(); }

static int read_int(const char *path, int lo, int hi, int def)
{
  FILE *f = fopen(path, "r");
  int v;
  if (f) { if (fscanf(f, "%d", &v) == 1 && v >= lo && v <= hi) def = v; fclose(f); }
  return def;
}

static void write_int(const char *path, int v)
{
  FILE *f = fopen(path, "w");
  if (f) { fprintf(f, "%d\n", v); fclose(f); }
}

static void scale_load(void)
{
  out800 = read_int(OUTPUT_FILE, 0, 1, 0);
  scale_mode = read_int(SCALE_FILE, 0, NSCALE - 1, 1);
  smooth = read_int(SMOOTH_FILE, 0, 1, 1);
  swap_ab = read_int(SWAPAB_FILE, 0, 1, 0);
}

static void scale_store(void)
{
  write_int(OUTPUT_FILE, out800);
  write_int(SCALE_FILE, scale_mode);
  write_int(SMOOTH_FILE, smooth);
  write_int(SWAPAB_FILE, swap_ab);
  sync();
}
static void report(void) { extern int npads; wr(R_FRONT, (uint32_t)fe_state | (fe_busy ? 16u : 0u) | (npads ? 32u : 0u)); }
static double temp_c(uint32_t b) { return (b & 0xFFFF) * 509.3140064 / 65536.0 - 280.2308787; }

static void apply_ctrl(uint32_t pulses)
{
  uint32_t v = game_bits | pulses;
  if (core_on) v |= C_ON;
  if (paused) v |= C_PAUSE;
  if (ffwd) v |= C_FFWD;
  if (menu_on) v |= C_MENU;
  if (overlay) v |= C_OVERLAY;
  if (dvi) v |= C_DVI;
  v |= (uint32_t)(volume & 15) << C_VOL_SH;
  wr(R_GBA_CTRL, v);
}

// ------------------------------------------------------------------ canvas + font
#define W 640
#define H 360
static uint8_t canvas[W * H];
static uint32_t shadow[W * H / 4];
static uint8_t *font;   // 65536 x 33 bytes (GNU Unifont)

enum { COL_CLEAR, COL_BG, COL_BG2, COL_PANEL, COL_SEL, COL_TEXT, COL_DIM, COL_ACCENT, COL_GOOD, COL_WARN, COL_LINE, COL_SHADE };
static const uint32_t palette[] = {
  0x000000, 0x101828, 0x16213a, 0x1e2c4c, 0x3a5fcd, 0xf2f4f8, 0x8c96aa, 0xffd166, 0x5fd38d, 0xff7b72, 0x2c3a5c, 0x0b1020,
};

static void set_palette(void)
{
  for (unsigned i = 0; i < 256; i++) wr(R_PALETTE + 4 * i, i < sizeof palette / 4 ? palette[i] : 0);
}

static void flush(void)
{
  volatile uint32_t *m = regs + MENU_WIN / 4;
  const uint32_t *c = (const uint32_t *)canvas;
  for (int i = 0; i < W * H / 4; i++)
    if (c[i] != shadow[i]) { m[i] = c[i]; shadow[i] = c[i]; }
}

static void fill(int x, int y, int w, int h, uint8_t col)
{
  for (int j = y; j < y + h; j++) {
    if (j < 0 || j >= H) continue;
    for (int i = x; i < x + w; i++) if (i >= 0 && i < W) canvas[j * W + i] = col;
  }
}

static uint32_t utf8_next(const char **s)
{
  const unsigned char *p = (const unsigned char *)*s;
  uint32_t c = *p++;
  if (c >= 0xF0 && p[0] && p[1] && p[2]) { c = ((c & 7) << 18) | ((p[0] & 63) << 12) | ((p[1] & 63) << 6) | (p[2] & 63); p += 3; }
  else if (c >= 0xE0 && p[0] && p[1]) { c = ((c & 15) << 12) | ((p[0] & 63) << 6) | (p[1] & 63); p += 2; }
  else if (c >= 0xC0 && p[0]) { c = ((c & 31) << 6) | (p[0] & 63); p += 1; }
  *s = (const char *)p;
  return c > 0xFFFF ? '?' : c;
}

static int glyph_w(uint32_t c) { if (!font) return 8; int w = font[c * 33]; return w ? w : 8; }

// draws UTF-8 text, returns end x; clips (with an ellipsis) at xmax
static int text(int x, int y, const char *s, uint8_t col, int xmax)
{
  while (*s) {
    uint32_t c = utf8_next(&s);
    int gw = glyph_w(c);
    if (x + gw > xmax) {
      for (int d = 0; d < 3 && x + 4 <= xmax; d++, x += 4) fill(x + 1, y + 12, 2, 2, col);
      break;
    }
    if (font) {
      const uint8_t *g = font + c * 33 + 1;
      for (int r = 0; r < 16; r++)
        for (int i = 0; i < gw; i++) {
          int bit = gw == 16 ? (g[r * 2 + i / 8] >> (7 - i % 8)) & 1 : (g[r] >> (7 - i)) & 1;
          if (bit && y + r >= 0 && y + r < H && x + i < W) canvas[(y + r) * W + x + i] = col;
        }
    }
    x += gw;
  }
  return x;
}

static int text_width(const char *s) { int w = 0; while (*s) w += glyph_w(utf8_next(&s)); return w; }

// ------------------------------------------------------------------ files / ROM list
static uint8_t *read_file(const char *p, size_t *len)
{
  FILE *f = fopen(p, "rb");
  if (!f) return NULL;
  fseek(f, 0, SEEK_END);
  long n = ftell(f);
  fseek(f, 0, SEEK_SET);
  uint8_t *b = malloc(n > 0 ? n : 1);
  if (fread(b, 1, n, f) != (size_t)n) { fclose(f); free(b); return NULL; }
  fclose(f);
  *len = n;
  return b;
}

static int has_ext(const char *n, const char *e)
{
  size_t a = strlen(n), b = strlen(e);
  return a > b && !strcasecmp(n + a - b, e);
}

#define MAX_ROMS 512
struct rom { char path[512]; char name[256]; char title[16]; char code[8]; long size; int has_sav; };
static struct rom roms[MAX_ROMS];
static int nroms;

static void sav_path(const char *rp, char *out)
{
  strcpy(out, rp);
  char *dot = strrchr(out, '.');
  strcpy(dot ? dot : out + strlen(out), ".sav");
}

static void scan_dir(const char *d, int depth)
{
  DIR *dp = opendir(d);
  if (!dp) return;
  struct dirent *e;
  while ((e = readdir(dp)) && nroms < MAX_ROMS) {
    char p[512];
    snprintf(p, sizeof p, "%s/%s", d, e->d_name);
    struct stat st;
    if (e->d_name[0] == '.' || stat(p, &st)) continue;
    if (S_ISDIR(st.st_mode)) {
      if (depth < 4 && strcmp(e->d_name, "System Volume Information")) scan_dir(p, depth + 1);
      continue;
    }
    if (!has_ext(e->d_name, ".gba")) continue;
    struct rom *r = &roms[nroms++];
    memset(r, 0, sizeof *r);
    snprintf(r->path, sizeof r->path, "%s", p);
    snprintf(r->name, sizeof r->name, "%.*s", (int)strlen(e->d_name) - 4, e->d_name);
    r->size = st.st_size;
    FILE *f = fopen(p, "rb");
    if (f) {
      uint8_t h[0xB0];
      if (fread(h, 1, sizeof h, f) == sizeof h) {
        for (int i = 0; i < 12; i++) r->title[i] = (h[0xA0 + i] >= 32 && h[0xA0 + i] < 127) ? h[0xA0 + i] : 0;
        for (int i = 0; i < 4; i++) r->code[i] = (h[0xAC + i] >= 32 && h[0xAC + i] < 127) ? h[0xAC + i] : '?';
      }
      fclose(f);
    }
    char s[600];
    sav_path(p, s);
    r->has_sav = access(s, F_OK) == 0;
  }
  closedir(dp);
}

static int cmp_rom(const void *a, const void *b) { return strcasecmp(((const struct rom *)a)->name, ((const struct rom *)b)->name); }

static void scan_roms(void)
{
  nroms = 0;
  scan_dir("/mnt/sd", 0);
  scan_dir("/mnt/usb", 0);
  scan_dir("/roms", 0);
  qsort(roms, nroms, sizeof roms[0], cmp_rom);
}

// ------------------------------------------------------------------ game setup
struct quirk { const char *code; uint32_t bits; };
// from the MiSTer GBA core quirk table (GBA.sv)
static const struct quirk quirks[] = {
  {"AR8", C_SRAMQ}, {"ARO", C_SRAMQ}, {"ALG", C_SRAMQ}, {"ALF", C_SRAMQ}, {"BLF", C_SRAMQ},
  {"BDB", C_SRAMQ}, {"BG3", C_SRAMQ}, {"BDV", C_SRAMQ}, {"A2Y", C_SRAMQ}, {"AI2", C_SRAMQ},
  {"BT4", C_SRAMQ},
  {"BPE", C_GPIO}, {"AXV", C_GPIO}, {"AXP", C_GPIO}, {"RZW", C_GPIO}, {"BKA", C_GPIO},
  {"BR4", C_GPIO}, {"V49", C_GPIO}, {"2GB", C_GPIO}, {"U3I", C_GPIO}, {"U32", C_GPIO}, {"U33", C_GPIO},
  {"BHG", C_SPRITE}, {"BGX", C_SPRITE},
  {NULL, 0}
};
static const char *nes_classic[] = {"FBME","FADE","FDKE","FDME","FEBE","FICE","FMRE","FP7E","FSME","FZLE",
  "FXVE","FLBE","FSRJ","FGZJ","FSDJ","FADJ","FM2J","FGGJ","FTWJ","FMKJ","FTBJ","FDDJ","FDMJ","FWCJ",
  "FVFJ","FCLJ","FMBJ","FSOJ","FBMJ","FMPJ","FXVJ","FPMJ","FZLJ","FEBJ","FICJ","FDKJ","FSMJ",NULL};

static char cur_sav[600];
static size_t save_size;
static int cur_game = -1;

static int memfind(const uint8_t *h, size_t n, const char *s)
{
  size_t m = strlen(s);
  for (size_t i = 0; i + m <= n; i++) if (!memcmp(h + i, s, m)) return 1;
  return 0;
}

static void save_store(void)
{
  if (!cur_sav[0] || !save_size) return;
  fe_busy = 1; report();
  uint8_t *b = malloc(save_size);
  volatile uint32_t *w = regs + SAVE_WIN / 4;
  for (size_t i = 0; i < save_size; i += 4) { uint32_t v = w[i / 4]; memcpy(b + i, &v, 4); }
  char tmp[700];
  snprintf(tmp, sizeof tmp, "%s.tmp", cur_sav);
  FILE *f = fopen(tmp, "wb");
  if (f) {
    fwrite(b, 1, save_size, f);
    fflush(f); fsync(fileno(f)); fclose(f);
    rename(tmp, cur_sav);
    sync();
    printf("saved %s (%zu bytes)\n", cur_sav, save_size);
  } else {
    printf("cannot write %s: %s\n", tmp, strerror(errno));
  }
  free(b);
  fe_busy = 0; report();
}

static void load_bios(const char *romdir)
{
  const char *cands[] = {"%s/gba_bios.bin", "/mnt/sd/gba/gba_bios.bin", "/mnt/usb/gba_bios.bin", "/roms/gba_bios.bin", NULL};
  for (int i = 0; cands[i]; i++) {
    char p[700];
    snprintf(p, sizeof p, cands[i], romdir);
    size_t n;
    uint8_t *b = read_file(p, &n);
    if (!b) continue;
    if (n != 16384) { free(b); continue; }
    wr(R_BIOS_ADDR, 0);
    for (int a = 0; a < 4096; a++) {
      uint32_t v;
      memcpy(&v, b + 4 * a, 4);
      wr(R_BIOS_DATA, v);
      // the PL hands each word to the GBA clock domain, then bumps the address
      for (int t = 0; t < 1000 && (rd(R_BIOS_ADDR) & 0xFFF) == (uint32_t)a; t++) ;
    }
    free(b);
    printf("BIOS: %s\n", p);
    return;
  }
  printf("BIOS: built-in open-source BIOS\n");
}

static void stop_game(void)
{
  if (cur_game >= 0 && core_on) save_store();
  core_on = 0; paused = 0; ffwd = 0;
  apply_ctrl(0);
  cur_game = -1;
}

static int load_game(int idx)
{
  const char *path = roms[idx].path;
  size_t n;
  uint8_t *b = read_file(path, &n);
  if (!b || n < 0xC0 || n > ROM_SIZE) { fprintf(stderr, "bad rom %s\n", path); free(b); return -1; }

  core_on = 0; paused = 0; ffwd = 0;
  fe_busy = 1; report();
  apply_ctrl(0);              // core off (reset)
  usleep(20000);

  // /dev/mem O_SYNC gives a Device mapping: only aligned accesses, so no memcpy
  uint32_t pad = (n + 7) & ~7u;
  uint8_t *tmp = calloc(1, pad);
  memcpy(tmp, b, n);
  volatile uint64_t *r64 = (volatile uint64_t *)rom;
  for (size_t i = 0; i < pad / 8; i++) { uint64_t v; memcpy(&v, tmp + 8 * i, 8); r64[i] = v; }
  free(tmp);
  pad = (n + 3) & ~3u;
  wr(R_ROMBASE, (uint32_t)ROM_BASE);
  wr(R_MAXPAK, (uint32_t)((pad / 4) - 1));

  char code[5] = {0};
  memcpy(code, b + 0xAC, 4);
  uint32_t bits = 0;
  for (int i = 0; quirks[i].code; i++) if (!strncmp(code, quirks[i].code, 3)) bits |= quirks[i].bits;
  for (int i = 0; nes_classic[i]; i++) if (!strcmp(code, nes_classic[i])) bits |= C_SRAMQ | C_REMAP;
  if (memfind(b, n, "FLASH1M_V")) bits |= C_FLASH1M;
  save_size = 0;
  if (memfind(b, n, "FLASH1M_V")) save_size = 131072;
  else if (memfind(b, n, "FLASH_V") || memfind(b, n, "FLASH512_V")) save_size = 65536;
  else if (memfind(b, n, "SRAM_V")) save_size = 32768;
  else if (memfind(b, n, "EEPROM_V")) save_size = 8192;
  free(b);
  game_bits = bits;

  sav_path(path, cur_sav);
  volatile uint32_t *w = regs + SAVE_WIN / 4;
  for (int i = 0; i < 32768; i++) w[i] = 0xFFFFFFFF;
  size_t sn;
  uint8_t *s = read_file(cur_sav, &sn);
  if (s) {
    if (sn > 131072) sn = 131072;
    if (!save_size) save_size = sn;
    for (size_t i = 0; i + 3 < sn; i += 4) { uint32_t v; memcpy(&v, s + i, 4); w[i / 4] = v; }
    free(s);
    printf("save: loaded %s (%zu bytes)\n", cur_sav, sn);
  }

  char romdir[512];
  strcpy(romdir, path);
  char *sl = strrchr(romdir, '/');
  if (sl) *sl = 0;
  load_bios(romdir);

  wr(R_RTC, (uint32_t)time(NULL));
  apply_ctrl(C_RTCNEW | C_SAVECLR);
  apply_ctrl(0);
  usleep(1000);
  core_on = 1;
  apply_ctrl(0);
  cur_game = idx;
  fe_busy = 0; report();
  printf("running %s  [%s] code %s  save %zu  quirks 0x%x\n", path, roms[idx].title, code, save_size, bits);

  FILE *lf = fopen("/mnt/sd/gba/last.txt", "w");
  if (lf) { fputs(path, lf); fclose(lf); }
  return 0;
}

// ------------------------------------------------------------------ game pads
#define MAX_PADS 8
static int pads[MAX_PADS];
int npads;
static uint32_t padkeys[MAX_PADS];
static int hatx[MAX_PADS], haty[MAX_PADS], axx[MAX_PADS], axy[MAX_PADS];
static int axmin[MAX_PADS][2], axmax[MAX_PADS][2];
static int nintendo_layout[MAX_PADS];   // HID pads reporting A (right) as BTN_SOUTH (8BitDo D-input, Nintendo)

#define TEST(b, a) ((a[(b) / 8] >> ((b) % 8)) & 1)

// number of /dev/input/event* nodes: a change means a pad came or went (wireless pads such as
// the Xbox 360 receiver's appear only when a controller connects)
static int count_event_nodes(void)
{
  int n = 0;
  DIR *d = opendir("/dev/input");
  if (!d) return 0;
  struct dirent *e;
  while ((e = readdir(d))) if (!strncmp(e->d_name, "event", 5)) n++;
  closedir(d);
  return n;
}
static int scanned_nodes = -1;

static void scan_pads(void)
{
  scanned_nodes = count_event_nodes();
  for (int i = 0; i < npads; i++) close(pads[i]);
  npads = 0;
  DIR *d = opendir("/dev/input");
  if (!d) return;
  struct dirent *e;
  while ((e = readdir(d)) && npads < MAX_PADS) {
    if (strncmp(e->d_name, "event", 5)) continue;
    char p[300];
    snprintf(p, sizeof p, "/dev/input/%s", e->d_name);
    int fd = open(p, O_RDONLY | O_NONBLOCK);
    if (fd < 0) continue;
    uint8_t keyb[KEY_MAX / 8 + 1] = {0};
    ioctl(fd, EVIOCGBIT(EV_KEY, sizeof keyb), keyb);
    if (!TEST(BTN_SOUTH, keyb) && !TEST(BTN_EAST, keyb) && !TEST(BTN_START, keyb) && !TEST(BTN_TRIGGER, keyb)) { close(fd); continue; }
    char name[128] = "?";
    ioctl(fd, EVIOCGNAME(sizeof name), name);
    struct input_id id = {0};
    ioctl(fd, EVIOCGID, &id);
    int k = npads++;
    nintendo_layout[k] = (id.vendor == 0x057e) ||
                         (id.vendor == 0x2dc8 && strncasecmp(name, "Microsoft", 9) && !strstr(name, "X-Box") && !strstr(name, "Xbox"));
    pads[k] = fd; padkeys[k] = 0; hatx[k] = haty[k] = axx[k] = axy[k] = 0;
    for (int a = 0; a < 2; a++) {
      struct input_absinfo ai;
      if (!ioctl(fd, EVIOCGABS(a ? ABS_Y : ABS_X), &ai)) { axmin[k][a] = ai.minimum; axmax[k][a] = ai.maximum; }
      else { axmin[k][a] = -32768; axmax[k][a] = 32767; }
    }
    printf("pad %d: %s (%s) %04x:%04x %s layout\n", k, name, p, id.vendor, id.product,
           nintendo_layout[k] ? "nintendo" : "xbox");
  }
  closedir(d);
}

static int key_of(int code, int nintendo)
{
  switch (code) {
    // GBA "A" = right face button, "B" = bottom one; X/Y act as alternates
    case BTN_EAST:  return nintendo ? K_B : K_A;
    case BTN_SOUTH: return nintendo ? K_A : K_B;
    case BTN_NORTH: return K_A;
    case BTN_WEST:  return K_B;
    case BTN_TL: case BTN_TL2: return K_L;
    case BTN_TR: case BTN_TR2: return K_R;
    case BTN_SELECT: return K_SEL;
    case BTN_START:  return K_START;
    case BTN_MODE:   return K_HOME;
    case BTN_DPAD_UP: return K_UP;
    case BTN_DPAD_DOWN: return K_DOWN;
    case BTN_DPAD_LEFT: return K_LEFT;
    case BTN_DPAD_RIGHT: return K_RIGHT;
    default: return -1;
  }
}

static int pads_lost;

static uint32_t poll_pads(int timeout_ms)
{
  struct pollfd pf[MAX_PADS];
  for (int i = 0; i < npads; i++) { pf[i].fd = pads[i]; pf[i].events = POLLIN; }
  if (npads) poll(pf, npads, timeout_ms); else usleep(timeout_ms * 1000);
  for (int k = 0; k < npads; k++) {
    struct input_event ev[64];
    ssize_t r;
    while ((r = read(pads[k], ev, sizeof ev)) > 0) {
      for (size_t j = 0; j < r / sizeof ev[0]; j++) {
        struct input_event *e = &ev[j];
        if (e->type == EV_KEY) {
          if (keytest) printf("pad %d key %#x %s\n", k, e->code, e->value ? "down" : "up");
          int g = key_of(e->code, nintendo_layout[k]);
          // pads label and place A/B differently (Xbox: A bottom, B right): let the user swap them
          if (swap_ab && (g == K_A || g == K_B)) g = (g == K_A) ? K_B : K_A;
          if (g >= 0) { if (e->value) padkeys[k] |= B(g); else padkeys[k] &= ~B(g); }
        } else if (e->type == EV_ABS) {
          if (keytest) printf("pad %d abs %#x = %d\n", k, e->code, e->value);
          if (e->code == ABS_HAT0X) hatx[k] = e->value;
          else if (e->code == ABS_HAT0Y) haty[k] = e->value;
          else if (e->code == ABS_X || e->code == ABS_Y) {
            int a = e->code == ABS_Y;
            int mid = (axmin[k][a] + axmax[k][a]) / 2, span = (axmax[k][a] - axmin[k][a]) / 2;
            int v = e->value - mid;
            int dir = v > span / 2 ? 1 : (v < -span / 2 ? -1 : 0);
            if (a) axy[k] = dir; else axx[k] = dir;
          }
        }
      }
    }
    if (r < 0 && errno == ENODEV) pads_lost = 1;
  }
  uint32_t s = 0;
  for (int k = 0; k < npads; k++) {
    s |= padkeys[k];
    if (hatx[k] < 0 || axx[k] < 0) s |= B(K_LEFT);
    if (hatx[k] > 0 || axx[k] > 0) s |= B(K_RIGHT);
    if (haty[k] < 0 || axy[k] < 0) s |= B(K_UP);
    if (haty[k] > 0 || axy[k] > 0) s |= B(K_DOWN);
  }
  return s;
}

// press events with auto-repeat for the menus
static uint32_t held_prev;
static double rep_t[16];
static uint32_t presses(uint32_t held)
{
  uint32_t p = held & ~held_prev;
  double t = now();
  for (int k = 0; k < 16; k++) {
    if (p & B(k)) rep_t[k] = t + 0.35;
    else if ((held & B(k)) && (k == K_UP || k == K_DOWN || k == K_L || k == K_R) && t >= rep_t[k]) { p |= B(k); rep_t[k] = t + 0.07; }
  }
  held_prev = held;
  return p;
}

// ------------------------------------------------------------------ screens
static int sel, top_row;
#define ROWS 12
#define ROW_H 22
#define LIST_Y 50

static void draw_list_body(const char *msg)
{
  fill(0, 0, W, H, COL_BG);
  fill(0, 0, W, 38, COL_BG2);
  fill(0, 38, W, 1, COL_LINE);
  text(16, 11, L("GBA · 游戏列表", "GBA · Game list"), COL_TEXT, 300);
  char buf[160];
  uint32_t bd = rd(R_BOARD);
  if (bd & (1u << 17))
    snprintf(buf, sizeof buf, L("%.0f°C  风扇%s   %d 个游戏", "%.0f°C  fan %s   %d games"), temp_c(bd),
             (bd & (1u << 16)) ? L("开", "on") : L("关", "off"), nroms);
  else
    snprintf(buf, sizeof buf, L("%d 个游戏", "%d games"), nroms);
  text(W - 16 - text_width(buf), 11, buf, COL_DIM, W);

  if (!nroms) {
    text(40, 110, L("没有找到游戏", "No games found"), COL_ACCENT, W);
    text(40, 140, L("把 .gba 文件（以及同名 .sav 存档、gba_bios.bin）", "Put .gba files (with matching .sav saves and gba_bios.bin)"), COL_TEXT, W);
    text(40, 160, L("放到 SD 卡第一个分区的 gba 文件夹里，或插上 U 盘。", "in the gba folder on the SD card's first partition, or on a USB stick."), COL_TEXT, W);
    text(40, 190, L("按 A 重新查找", "Press A to search again"), COL_DIM, W);
  } else {
    if (sel < top_row) top_row = sel;
    if (sel >= top_row + ROWS) top_row = sel - ROWS + 1;
    for (int r = 0; r < ROWS && top_row + r < nroms; r++) {
      int i = top_row + r, y = LIST_Y + r * ROW_H;
      if (i == sel) fill(10, y - 2, W - 24, ROW_H, COL_SEL);
      text(22, y + 1, roms[i].name, COL_TEXT, W - 110);
      if (roms[i].has_sav) text(W - 80, y + 1, L("存档", "save"), i == sel ? COL_TEXT : COL_GOOD, W);
    }
    if (nroms > ROWS) {
      int bh = ROWS * ROW_H * ROWS / nroms, by = LIST_Y - 2 + (ROWS * ROW_H - bh) * top_row / (nroms - ROWS);
      fill(W - 9, LIST_Y - 2, 3, ROWS * ROW_H, COL_LINE);
      fill(W - 9, by, 3, bh, COL_DIM);
    }
    fill(0, 318, W, 1, COL_LINE);
    struct rom *g = &roms[sel];
    snprintf(buf, sizeof buf, "%s   %s   %.1f MB", g->title, g->code, g->size / 1048576.0);
    text(16, 321, buf, COL_DIM, W - 16);
  }
  fill(0, 340, W, 20, COL_BG2);
  text(16, 342, msg ? msg : L("↑↓ 选择  L/R 翻页  A 开始  SELECT 设置  游戏中按 HOME 出菜单",
                               "↑↓ select  L/R page  A start  SELECT settings  HOME in game: menu"),
       msg ? COL_ACCENT : COL_DIM, W - 8);
}

static void draw_list(const char *msg) { draw_list_body(msg); flush(); }

// ------------------------------------------------------------------ settings
enum { ST_OUT, ST_SCALE, ST_SMOOTH, ST_SWAP, ST_FAN, ST_LANG, NST };
static const char *set_names[2][NST] = {
  {"输出分辨率", "画面", "平滑", "交换 A/B 键", "风扇", "语言"},
  {"Output", "Picture", "Smoothing", "Swap A/B", "Fan", "Language"}};
static const char *fan_names[2][3] = {{"自动", "常开", "关"}, {"Auto", "On", "Off"}};

static void set_value(int id, char *v, size_t n)
{
  switch (id) {
  case ST_OUT:    snprintf(v, n, "◀ %s ▶", out_names[out800]); break;
  case ST_SCALE:  snprintf(v, n, "◀ %s ▶", scale_names[lang][scale_mode]); break;
  case ST_SMOOTH: snprintf(v, n, "%s", smooth ? L("开", "On") : L("关", "Off")); break;
  case ST_SWAP:   snprintf(v, n, "%s", swap_ab ? L("开", "On") : L("关", "Off")); break;
  case ST_FAN:    snprintf(v, n, "%s  %.0f°C", fan_names[lang][fan_mode], temp_c(rd(R_BOARD))); break;
  default:        snprintf(v, n, "%s", L("中文", "English")); break;
  }
}

// dir: -1 left, +1 right / A
static void set_change(int id, int dir)
{
  switch (id) {
  case ST_OUT:    out800 = !out800; output_apply(); scale_store(); break;
  case ST_SCALE:  scale_mode = (scale_mode + NSCALE + dir) % NSCALE; scale_apply(); scale_store(); break;
  case ST_SMOOTH: smooth = !smooth; scale_apply(); scale_store(); break;
  case ST_SWAP:   swap_ab = !swap_ab; scale_store(); break;
  case ST_FAN:    fan_mode = (fan_mode + 3 + dir) % 3; wr(R_FAN_MODE, fan_mode); break;
  default:        lang = !lang; lang_store(); break;
  }
}

#define MROW 26   // menu row height
// one menu row: label on the left, value on the right
static void menu_row(int px, int pw, int y, int selected, const char *label, const char *value)
{
  if (selected) fill(px + 8, y - 3, pw - 16, MROW - 2, COL_SEL);
  text(px + 24, y, label, COL_TEXT, px + pw);
  if (value && value[0]) text(px + pw - 24 - text_width(value), y, value, COL_ACCENT, px + pw);
}

// pause menu: four game items, the settings, then save & quit
#define NGM (5 + NST)
enum { GM_RESUME, GM_RESTART, GM_FFWD, GM_VOL, GM_SET0, GM_QUIT = GM_SET0 + NST };
static const char *game_menu_items[2][4] = {
  {"继续游戏", "重新开始", "快进", "音量"}, {"Resume", "Restart", "Fast-forward", "Volume"}};
static int gm_sel;

static void draw_game_menu(void)
{
  memset(canvas, COL_CLEAR, sizeof canvas);    // transparent: the paused game shows behind
  int pw = 320, ph = 50 + NGM * MROW, px = (W - pw) / 2, py = (H - ph) / 2;
  fill(px - 2, py - 2, pw + 4, ph + 4, COL_LINE);
  fill(px, py, pw, ph, COL_SHADE);
  fill(px, py, pw, 34, COL_BG2);
  text(px + 16, py + 9, cur_game >= 0 ? roms[cur_game].name : "", COL_TEXT, px + pw - 16);
  for (int i = 0; i < NGM; i++) {
    char v[40] = "";
    const char *label;
    if (i < GM_SET0) {
      label = game_menu_items[lang][i];
      if (i == GM_FFWD) strcpy(v, ffwd ? L("开", "On") : L("关", "Off"));
      if (i == GM_VOL) snprintf(v, sizeof v, "◀ %d/8 ▶", 8 - (volume > 8 ? 8 : volume));
    } else if (i < GM_QUIT) {
      label = set_names[lang][i - GM_SET0];
      set_value(i - GM_SET0, v, sizeof v);
    } else {
      label = L("保存并回到游戏列表", "Save and back to list");
    }
    menu_row(px, pw, py + 44 + i * MROW, i == gm_sel, label, v);
  }
  flush();
}

// settings panel over the game list (SELECT or HOME)
#define NSP (NST + 1)
static int sp_sel;

static void draw_settings(void)
{
  draw_list_body(L("↑↓ 选择  ←→ / A 修改  B 返回", "↑↓ select  ←→ / A change  B back"));
  int pw = 340, ph = 50 + NSP * MROW, px = (W - pw) / 2, py = (H - 20 - ph) / 2;
  fill(px - 2, py - 2, pw + 4, ph + 4, COL_LINE);
  fill(px, py, pw, ph, COL_SHADE);
  fill(px, py, pw, 34, COL_BG2);
  text(px + 16, py + 9, L("设置", "Settings"), COL_TEXT, px + pw - 16);
  for (int i = 0; i < NSP; i++) {
    char v[40] = "";
    if (i < NST) set_value(i, v, sizeof v);
    menu_row(px, pw, py + 44 + i * MROW, i == sp_sel, i < NST ? set_names[lang][i] : L("返回", "Back"), v);
  }
  flush();
}

static void on_sig(int s) { (void)s; quit = 1; }

// test hook: names written to /tmp/inject ("A B UP DOWN LEFT RIGHT L R START SELECT HOME")
// act as one momentary press each loop iteration, so the UI can be driven over the serial console
static char inject_buf[256];
static int inject_pos;
static uint32_t injected(void)
{
  if (!inject_buf[inject_pos]) {
    inject_pos = 0; inject_buf[0] = 0;
    FILE *f = fopen("/tmp/inject", "r");
    if (!f) return 0;
    size_t n = fread(inject_buf, 1, sizeof inject_buf - 1, f);
    inject_buf[n] = 0;
    fclose(f);
    unlink("/tmp/inject");
  }
  static const char *names[] = {"A", "B", "SELECT", "START", "RIGHT", "LEFT", "UP", "DOWN", "R", "L", "HOME"};
  char tok[16];
  int n = 0;
  while (inject_buf[inject_pos] == ' ' || inject_buf[inject_pos] == '\n') inject_pos++;
  while (inject_buf[inject_pos] && inject_buf[inject_pos] != ' ' && inject_buf[inject_pos] != '\n' && n < 15) tok[n++] = inject_buf[inject_pos++];
  tok[n] = 0;
  for (int k = 0; k <= K_HOME; k++) if (n && !strcasecmp(tok, names[k])) return B(k);
  return 0;
}

int main(int argc, char **argv)
{
  const char *rom_arg = NULL;
  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "--auto")) ;
    else if (!strcmp(argv[i], "--rom") && i + 1 < argc) rom_arg = argv[++i];
    else if (!strcmp(argv[i], "--keytest")) keytest = 1;
    else if (!strcmp(argv[i], "--dvi")) dvi = 1;
    else if (!strcmp(argv[i], "--vol") && i + 1 < argc) volume = atoi(argv[++i]) & 15;
    else if (argv[i][0] != '-') rom_arg = argv[i];
  }
  setvbuf(stdout, NULL, _IOLBF, 0);
  signal(SIGINT, on_sig);
  signal(SIGTERM, on_sig);

  int mfd = open("/dev/mem", O_RDWR | O_SYNC);
  if (mfd < 0) { perror("/dev/mem"); return 1; }
  regs = mmap(NULL, CTRL_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, mfd, CTRL_BASE);
  rom = mmap(NULL, ROM_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, mfd, ROM_BASE);
  if (regs == MAP_FAILED || rom == MAP_FAILED) { perror("mmap"); return 1; }
  printf("PL id %08x status %08x\n", rd(R_ID), rd(R_STATUS));

  size_t fn;
  font = read_file("/usr/share/unifont.bin", &fn);
  if (font && fn != 65536 * 33) { free(font); font = NULL; }
  if (!font) printf("no font, menu text disabled\n");

  lang_load();
  scale_load();
  output_apply();
  set_palette();
  memset(shadow, 0xA5, sizeof shadow);   // force a full first flush
  scan_roms();
  scan_pads();
  printf("%d ROMs\n", nroms);

  // start with the cursor on the last played game
  char last[512] = "";
  FILE *lf = fopen("/mnt/sd/gba/last.txt", "r");
  if (lf) { if (fgets(last, sizeof last, lf)) last[strcspn(last, "\n")] = 0; fclose(lf); }
  for (int i = 0; i < nroms; i++) if (!strcmp(roms[i].path, last)) sel = i;

  enum { S_LIST, S_SET, S_GAME, S_GMENU } st = S_LIST;
  if (rom_arg) {
    for (int i = 0; i < nroms; i++) if (!strcmp(roms[i].path, rom_arg)) sel = i;
    if (nroms && !load_game(sel)) st = S_GAME;
  }
  menu_on = st == S_LIST; overlay = 0;
  apply_ctrl(0);
  if (st == S_LIST) draw_list(NULL);
  double last_hdr = now();

  double last_scan = now(), last_dirty = 0, last_stat = now(), combo_t = 0;
  uint32_t last_keys = ~0u;

  while (!quit) {
    uint32_t held = poll_pads(st == S_GAME ? 10 : 15);
    static uint32_t inj_prev;
    uint32_t inj = 0;
    if (inj_prev) { inj_prev = 0; usleep(100000); }   // release between injected presses
    else { inj = injected(); inj_prev = inj; }
    held |= inj;
    uint32_t bk = rd(R_BOARD);
    if (bk & (1u << 18)) held |= B(K_HOME);        // PL_KEY1: in-game menu / same as HOME
    static int k2_prev;
    int k2 = (bk >> 19) & 1;
    if (k2 && !k2_prev && st == S_GAME) { ffwd = !ffwd; apply_ctrl(0); }   // PL_KEY2: fast-forward
    k2_prev = k2;
    uint32_t p = presses(held);
    double t = now();

    if (st == S_LIST) {
      if (nroms) {
        int old = sel;
        if (p & B(K_UP)) sel = (sel + nroms - 1) % nroms;
        if (p & B(K_DOWN)) sel = (sel + 1) % nroms;
        if (p & B(K_L)) sel = sel >= ROWS ? sel - ROWS : 0;
        if (p & B(K_R)) sel = sel + ROWS < nroms ? sel + ROWS : nroms - 1;
        if (sel != old) draw_list(NULL);
        if (p & (B(K_A) | B(K_START))) {
          draw_list(L("正在载入……", "Loading…"));
          if (load_game(sel) == 0) {
            st = S_GAME; menu_on = 0; overlay = 0; apply_ctrl(0);
            held_prev = held; last_keys = ~0u;
          } else draw_list(L("载入失败", "Load failed"));
        }
        if (p & (B(K_SEL) | B(K_HOME))) { st = S_SET; sp_sel = 0; draw_settings(); }
      } else if (p & B(K_A)) { scan_roms(); draw_list(NULL); }
      else if (p & (B(K_SEL) | B(K_HOME))) { st = S_SET; sp_sel = 0; draw_settings(); }
    } else if (st == S_SET) {
      int redraw = 0;
      if (p & B(K_UP)) { sp_sel = (sp_sel + NSP - 1) % NSP; redraw = 1; }
      if (p & B(K_DOWN)) { sp_sel = (sp_sel + 1) % NSP; redraw = 1; }
      if (sp_sel < NST && (p & (B(K_A) | B(K_LEFT) | B(K_RIGHT)))) {
        set_change(sp_sel, (p & B(K_LEFT)) ? -1 : 1); redraw = 1;
      }
      if ((p & (B(K_B) | B(K_SEL) | B(K_HOME))) || (sp_sel == NST && (p & B(K_A)))) {
        st = S_LIST; draw_list(NULL);
      } else if (redraw) draw_settings();
    } else if (st == S_GAME) {
      uint32_t gk = held & 0x3FF;
      // in-game menu: HOME, or SELECT+START held for one second
      int combo = (held & B(K_SEL)) && (held & B(K_START));
      if (!combo) combo_t = 0; else if (!combo_t) combo_t = t;
      if ((p & B(K_HOME)) || (combo_t && t - combo_t > 1.0)) {
        combo_t = 0;
        st = S_GMENU; gm_sel = 0; paused = 1; menu_on = 1; overlay = 1;
        wr(R_KEYS, 0); last_keys = 0;
        draw_game_menu();
        apply_ctrl(0);
        continue;
      }
      if (gk != last_keys) {
        wr(R_KEYS, gk);
        if (keytest) printf("GBA keys %03x\n", gk);
        last_keys = gk;
      }
      // save write-back: the core flags writes; flush 2 s after the last one
      uint32_t s = rd(R_GBA_STAT);
      if (s & 7) { apply_ctrl(C_SAVECLR); apply_ctrl(0); last_dirty = t; }
      else if (last_dirty && t - last_dirty > 2.0) { save_store(); last_dirty = 0; }
    } else if (st == S_GMENU) {
      int redraw = 0;
      if (p & B(K_UP)) { gm_sel = (gm_sel + NGM - 1) % NGM; redraw = 1; }
      if (p & B(K_DOWN)) { gm_sel = (gm_sel + 1) % NGM; redraw = 1; }
      if ((p & (B(K_LEFT) | B(K_RIGHT))) && gm_sel == GM_VOL) {
        if (p & B(K_LEFT)) volume = volume < 8 ? volume + 1 : 8;     // quieter
        if (p & B(K_RIGHT)) volume = volume > 0 ? volume - 1 : 0;
        apply_ctrl(0); redraw = 1;
      }
      if ((p & (B(K_B) | B(K_HOME))) || ((p & B(K_A)) && gm_sel == GM_RESUME)) {
        st = S_GAME; paused = 0; menu_on = 0; overlay = 0; apply_ctrl(0);
        held_prev = held | B(K_A) | B(K_B);   // don't leak the button into the game
        last_keys = ~0u;
        continue;
      }
      if ((p & B(K_A)) && gm_sel == GM_RESTART) {
        save_store();
        load_game(cur_game);
        st = S_GAME; menu_on = 0; overlay = 0; apply_ctrl(0);
        last_keys = ~0u;
        continue;
      }
      if ((p & (B(K_A) | B(K_LEFT) | B(K_RIGHT))) && gm_sel == GM_FFWD) { ffwd = !ffwd; apply_ctrl(0); redraw = 1; }
      if ((p & (B(K_A) | B(K_LEFT) | B(K_RIGHT))) && gm_sel >= GM_SET0 && gm_sel < GM_QUIT) {
        set_change(gm_sel - GM_SET0, (p & B(K_LEFT)) ? -1 : 1); redraw = 1;
      }
      if ((p & B(K_A)) && gm_sel == GM_QUIT) {
        stop_game();
        scan_roms();
        st = S_LIST; menu_on = 1; overlay = 0;
        apply_ctrl(0);
        draw_list(NULL);
        continue;
      }
      if (redraw) draw_game_menu();
    }

    if (pads_lost || (t - last_scan > 2.0 && (npads == 0 || count_event_nodes() != scanned_nodes))) {
      pads_lost = 0; scan_pads();
    }
    if (t - last_scan > 2.0) last_scan = t;
    int want = (st == S_LIST || st == S_SET) ? 1 : st == S_GAME ? 2 : 3;
    if (want != fe_state) fe_state = want;
    static uint32_t last_rep = ~0u;
    uint32_t rep_v = (uint32_t)fe_state | (fe_busy ? 16u : 0u) | (npads ? 32u : 0u);
    if (rep_v != last_rep) { report(); last_rep = rep_v; }
    if (st == S_LIST && t - last_hdr > 5.0) { draw_list(NULL); last_hdr = t; }   // refresh temperature
    if (t - last_stat > 30.0 && st != S_LIST) {
      printf("frames %u pc %08x romreads %u\n", rd(R_FRAMES), rd(R_DBG_PC), rd(R_ROM_READS));
      last_stat = t;
    }
  }
  if (cur_game >= 0) save_store();
  return 0;
}
