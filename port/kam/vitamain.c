/* KaM Remake Vita - graphics and input host (C side).
 *
 * The engine renders into a virtual screen (like the Android port, which uses a
 * fixed-size surface that the display scaler stretches). Here glViewport and
 * glScissor are wrapped so the virtual size maps onto the 960x544 framebuffer.
 * GL entry points reach dglOpenGL through dlsym() (port/rt/vitahost.c), which
 * asks vr_gl_lookup() below.
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later */
#include <AL/al.h>
#include <AL/alc.h>
#include <psp2/ctrl.h>
#include <psp2/kernel/clib.h>
#include <psp2/io/fcntl.h>
#include <psp2/kernel/sysmem.h>
#include <psp2/kernel/processmgr.h>
#include <psp2/kernel/threadmgr.h>
#include <psp2/power.h>
#include <psp2/touch.h>
#include <stdlib.h>
#include <string.h>
#include <vitaGL.h>

#define SCREEN_W 960
#define SCREEN_H 544
#define TOUCH_W 1920
#define TOUCH_H 1088

typedef void *(*vr_proc_lookup_fn)(const char *name);
extern void vr_set_proc_lookup(vr_proc_lookup_fn fn);
extern void vr_log_printf(const char *fmt, ...);

static float g_sx = 1.0f, g_sy = 1.0f;
static int g_vw = SCREEN_W, g_vh = SCREEN_H;

/* ---- zlib inflate for KM_VitaZ.pas (C zlib is several times faster than paszlib) ---- */
#include <zlib.h>

void *vr_inflate_new(void)
{
    z_stream *z = calloc(1, sizeof(*z));
    if (z && inflateInit(z) != Z_OK) {
        free(z);
        z = NULL;
    }
    return z;
}

/* Inflates from in into out. *used = input bytes consumed, returns output bytes.
 * *status: 0 = more to come, 1 = stream end, -1 = error. */
int vr_inflate(void *s, const void *in, int in_len, int *used, void *out, int out_len, int *status)
{
    z_stream *z = s;
    z->next_in = (Bytef *)in;
    z->avail_in = in_len;
    z->next_out = out;
    z->avail_out = out_len;
    int r = inflate(z, Z_NO_FLUSH);
    *used = in_len - z->avail_in;
    *status = r == Z_STREAM_END ? 1 : (r == Z_OK || r == Z_BUF_ERROR) ? 0 : -1;
    if (*status < 0)
        vr_log_printf("[zlib] inflate error %d\n", r);
    return out_len - z->avail_out;
}

void vr_inflate_free(void *s)
{
    inflateEnd(s);
    free(s);
}

/* Deflate for saves (FPC's paszlib compressor stalled autosaves for ~1.8 s). level -1..9 */
void *vr_deflate_new(int level)
{
    z_stream *z = calloc(1, sizeof(*z));
    if (z && deflateInit(z, level) != Z_OK) {
        free(z);
        z = NULL;
    }
    return z;
}

/* Deflates in (finish != 0: no more input after this). *used = input consumed, returns output bytes.
 * *status: 0 = call again / ok, 1 = stream end, -1 = error. */
int vr_deflate(void *s, const void *in, int in_len, int *used, void *out, int out_len, int finish, int *status)
{
    z_stream *z = s;
    z->next_in = (Bytef *)in;
    z->avail_in = in_len;
    z->next_out = out;
    z->avail_out = out_len;
    int r = deflate(z, finish ? Z_FINISH : Z_NO_FLUSH);
    *used = in_len - z->avail_in;
    *status = r == Z_STREAM_END ? 1 : (r == Z_OK || r == Z_BUF_ERROR) ? 0 : -1;
    if (*status < 0)
        vr_log_printf("[zlib] deflate error %d\n", r);
    return out_len - z->avail_out;
}

void vr_deflate_free(void *s)
{
    deflateEnd(s);
    free(s);
}

static void w_glViewport(GLint x, GLint y, GLsizei w, GLsizei h)
{
    glViewport((GLint)(x * g_sx), (GLint)(y * g_sy), (GLsizei)(w * g_sx + 0.5f), (GLsizei)(h * g_sy + 0.5f));
}

static void w_glScissor(GLint x, GLint y, GLsizei w, GLsizei h)
{
    glScissor((GLint)(x * g_sx), (GLint)(y * g_sy), (GLsizei)(w * g_sx + 0.5f), (GLsizei)(h * g_sy + 0.5f));
}

/* The UI draws flat shapes (slider tracks, check boxes, bevels) with texture 0 bound and
 * GL_TEXTURE_2D still enabled. Desktop GL then draws untextured (incomplete texture), vitaGL
 * samples an empty texture and the shape disappears. So texturing is really enabled only
 * while the engine wants it on and a real texture is bound (per texture unit). */
#define MAX_UNITS 4
static int g_unit;
static GLboolean g_tex_wanted[MAX_UNITS];
static GLuint g_tex_bound[MAX_UNITS];

static void tex_apply(void)
{
    if (g_tex_wanted[g_unit] && g_tex_bound[g_unit])
        glEnable(GL_TEXTURE_2D);
    else
        glDisable(GL_TEXTURE_2D);
}

static void w_glEnable(GLenum cap)
{
    if (cap == GL_TEXTURE_2D && g_unit < MAX_UNITS) {
        g_tex_wanted[g_unit] = GL_TRUE;
        tex_apply();
    } else
        glEnable(cap);
}

static void w_glDisable(GLenum cap)
{
    if (cap == GL_TEXTURE_2D && g_unit < MAX_UNITS) {
        g_tex_wanted[g_unit] = GL_FALSE;
        tex_apply();
    } else
        glDisable(cap);
}

/* Texture filtering. The engine asks for GL_NEAREST (grainy KaM look), which is right at 1:1
 * but drops whole pixel rows when the virtual screen is scaled down (menus: 1270x720 on
 * 960x544), so small text becomes unreadable. While scaled, textures are switched to
 * GL_LINEAR when they get bound; at 1:1 they get the engine's own filter back. */
#define MAX_TEX 8192
static GLint g_filt_min[MAX_TEX], g_filt_mag[MAX_TEX];
static unsigned char g_filt_mode[MAX_TEX]; /* 0 = engine filter applied, 1 = linear */
static int g_scaled;

static void filter_sync(GLuint tex)
{
    if (!tex || tex >= MAX_TEX || g_filt_mode[tex] == g_scaled)
        return;
    g_filt_mode[tex] = g_scaled;
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, g_scaled ? GL_LINEAR : (g_filt_min[tex] ? g_filt_min[tex] : GL_NEAREST));
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, g_scaled ? GL_LINEAR : (g_filt_mag[tex] ? g_filt_mag[tex] : GL_NEAREST));
}

static void w_glTexParameteri(GLenum target, GLenum pname, GLint param)
{
    GLuint tex = g_unit < MAX_UNITS ? g_tex_bound[g_unit] : 0;
    if (target == GL_TEXTURE_2D && tex && tex < MAX_TEX &&
        (pname == GL_TEXTURE_MIN_FILTER || pname == GL_TEXTURE_MAG_FILTER)) {
        if (pname == GL_TEXTURE_MIN_FILTER)
            g_filt_min[tex] = param;
        else
            g_filt_mag[tex] = param;
        g_filt_mode[tex] = g_scaled;
        if (g_scaled)
            param = GL_LINEAR;
    }
    glTexParameteri(target, pname, param);
}

static void w_glBindTexture(GLenum target, GLuint tex)
{
    glBindTexture(target, tex);
    if (target == GL_TEXTURE_2D && g_unit < MAX_UNITS) {
        g_tex_bound[g_unit] = tex;
        filter_sync(tex);
        tex_apply();
    }
}

static void w_glActiveTexture(GLenum unit)
{
    glActiveTexture(unit);
    g_unit = unit - GL_TEXTURE0;
}

static GLboolean w_glIsEnabled(GLenum cap)
{
    if (cap == GL_TEXTURE_2D && g_unit < MAX_UNITS)
        return g_tex_wanted[g_unit];
    return glIsEnabled(cap);
}

/* The engine uploads every texture as RGBA bytes and asks for a smaller internal format
 * (GL_RGB5_A1 for sprites, GL_ALPHA for team color masks). vitaGL picks the stored format
 * from the data type, so it would keep them as 32-bit RGBA. Convert the data here so they
 * really take 2 and 1 bytes per pixel (sprite textures need ~300 MB otherwise). */
static unsigned g_tex_count, g_tex_bytes;
static void w_glTexImage2D(GLenum target, GLint level, GLint ifmt, GLsizei w, GLsizei h, GLint border,
                           GLenum fmt, GLenum type, const void *data)
{
    int n = w * h;
    g_tex_count++;
    g_tex_bytes += (unsigned)n * (ifmt == GL_RGB5_A1 ? 2 : ifmt == GL_ALPHA ? 1 : 4);
    if (data && fmt == GL_RGBA && type == GL_UNSIGNED_BYTE && ifmt == GL_RGB5_A1) {
        const unsigned char *s = data;
        unsigned short *d = malloc(n * 2);
        if (d) {
            for (int i = 0; i < n; i++, s += 4)
                d[i] = ((s[0] >> 3) << 11) | ((s[1] >> 3) << 6) | ((s[2] >> 3) << 1) | (s[3] >> 7);
            glTexImage2D(target, level, GL_RGBA, w, h, border, GL_RGBA, GL_UNSIGNED_SHORT_5_5_5_1, d);
            free(d);
            return;
        }
    }
    if (data && fmt == GL_RGBA && type == GL_UNSIGNED_BYTE && ifmt == GL_ALPHA) {
        const unsigned char *s = data;
        unsigned char *d = malloc(n);
        if (d) {
            for (int i = 0; i < n; i++)
                d[i] = s[i * 4 + 3];
            glTexImage2D(target, level, GL_ALPHA, w, h, border, GL_ALPHA, GL_UNSIGNED_BYTE, d);
            free(d);
            return;
        }
    }
    glTexImage2D(target, level, ifmt, w, h, border, fmt, type, data);
}

/* Fallback for GL entry points vitaGL does not implement: does nothing, returns 0.
 * Safe with the AAPCS calling convention whatever the arguments are. */
static int gl_missing(void) { return 0; }

static void *vr_gl_lookup(const char *name)
{
    /* openal.pas loads OpenAL the same way; OpenAL Soft is linked statically */
    if (!strncmp(name, "alc", 3))
        return alcGetProcAddress(NULL, name);
    if (!strncmp(name, "al", 2) && strncmp(name, "alu", 3))
        return alGetProcAddress(name);
    if (!strcmp(name, "glViewport"))
        return (void *)w_glViewport;
    if (!strcmp(name, "glScissor"))
        return (void *)w_glScissor;
    if (!strcmp(name, "glTexImage2D"))
        return (void *)w_glTexImage2D;
    if (!strcmp(name, "glEnable"))
        return (void *)w_glEnable;
    if (!strcmp(name, "glDisable"))
        return (void *)w_glDisable;
    if (!strcmp(name, "glBindTexture"))
        return (void *)w_glBindTexture;
    if (!strcmp(name, "glActiveTexture") || !strcmp(name, "glActiveTextureARB"))
        return (void *)w_glActiveTexture;
    if (!strcmp(name, "glIsEnabled"))
        return (void *)w_glIsEnabled;
    if (!strcmp(name, "glTexParameteri"))
        return (void *)w_glTexParameteri;
    void *p = vglGetProcAddress(name);
    if (!p) {
        /* dglOpenGL asks for every extension entry point; only log core-looking names */
        if (!strstr(name, "SUN") && !strstr(name, "ATI") && !strstr(name, "NV") && !strstr(name, "APPLE") &&
            !strstr(name, "SGI") && !strstr(name, "INTEL") && !strstr(name, "AMD") && !strstr(name, "MESA"))
            sceClibPrintf("[gl] missing %s\n", name);
        p = (void *)gl_missing;
    }
    return p;
}

/* Sets the virtual screen size the engine renders to (scaled onto 960x544). */
void vr_gl_set_virtual(int vw, int vh)
{
    g_vw = vw;
    g_vh = vh;
    g_sx = (float)SCREEN_W / vw;
    g_sy = (float)SCREEN_H / vh;
    g_scaled = vw != SCREEN_W || vh != SCREEN_H;
}

/* Microseconds since the process started (for frame timing). */
long long vr_time_us(void)
{
    return (long long)sceKernelGetProcessTimeWide();
}

/* CPU / GPU clocks in MHz (CPU 333 or 444, GPU 166 or 222). Higher = faster but drains the battery. */
void vr_set_clocks(int cpu, int gpu)
{
    scePowerSetArmClockFrequency(cpu);
    scePowerSetBusClockFrequency(cpu >= 444 ? 222 : 166);
    scePowerSetGpuClockFrequency(gpu);
    scePowerSetGpuXbarClockFrequency(gpu >= 222 ? 166 : 111);
    sceClibPrintf("[gl] clocks: cpu %d, gpu %d MHz\n", scePowerGetArmClockFrequency(), scePowerGetGpuClockFrequency());
}

/* Sleeps (lets the CPU idle: saves battery when the frame rate is capped). */
void vr_sleep_us(int us)
{
    if (us > 0)
        sceKernelDelayThread(us);
}

/* Starts vitaGL. vw x vh is the virtual screen the engine renders to. */
int vr_gl_init(int vw, int vh)
{
    vr_gl_set_virtual(vw, vh);
    vr_set_proc_lookup(vr_gl_lookup);
    SceKernelFreeMemorySizeInfo mi;
    mi.size = sizeof(mi);
    sceKernelGetFreeMemorySize(&mi);
    vr_log_printf("[gl] free memory: user %d MB, cdram %d MB, phycont %d MB\n",
                  mi.size_user >> 20, mi.size_cdram >> 20, mi.size_phycont >> 20);
    /* Legacy pool: memory for immediate mode (glBegin/glEnd), which KaM uses everywhere */
    if (!vglInitExtended(8 * 1024 * 1024, SCREEN_W, SCREEN_H, 16 * 1024 * 1024, SCE_GXM_MULTISAMPLE_NONE))
        sceClibPrintf("[gl] vglInitExtended returned false, continuing\n");
    sceTouchSetSamplingState(SCE_TOUCH_PORT_FRONT, SCE_TOUCH_SAMPLING_STATE_START);
    sceTouchSetSamplingState(SCE_TOUCH_PORT_BACK, SCE_TOUCH_SAMPLING_STATE_START);
    sceCtrlSetSamplingMode(SCE_CTRL_MODE_ANALOG_WIDE);
    return 1;
}

/* Logs vitaGL memory pools (free / total MB). */
void vr_gl_mem_report(void)
{
    sceClibPrintf("[gl] pools free/total MB: vram %u/%u, ram %u/%u, phycont %u/%u, cdlg %u/%u, tex uploads %u MB\n",
                  vglMemFree(VGL_MEM_VRAM) >> 20, vglMemTotal(VGL_MEM_VRAM) >> 20,
                  vglMemFree(VGL_MEM_RAM) >> 20, vglMemTotal(VGL_MEM_RAM) >> 20,
                  vglMemFree(VGL_MEM_PHYCONT) >> 20, vglMemTotal(VGL_MEM_PHYCONT) >> 20,
                  vglMemFree(VGL_MEM_BUDGET) >> 20, vglMemTotal(VGL_MEM_BUDGET) >> 20, g_tex_bytes >> 20);
}

/* Draws the stick-driven mouse cursor (an arrow) at virtual coordinates x, y, on top of the frame. */
void vr_draw_cursor(float x, float y)
{
    static const float arrow[] = {0, 0, 0, 18, 5, 14, 8, 21, 11, 20, 8, 13, 13, 13};
    float sx = x * g_sx, sy = y * g_sy;
    GLint vp[4];
    GLboolean scissor = glIsEnabled(GL_SCISSOR_TEST), depth = glIsEnabled(GL_DEPTH_TEST);
    glGetIntegerv(GL_VIEWPORT, vp);
    glViewport(0, 0, SCREEN_W, SCREEN_H);
    glDisable(GL_SCISSOR_TEST);
    glDisable(GL_DEPTH_TEST);
    glDisable(GL_TEXTURE_2D);
    glMatrixMode(GL_PROJECTION);
    glPushMatrix();
    glLoadIdentity();
    glOrtho(0, SCREEN_W, SCREEN_H, 0, -1, 1);
    glMatrixMode(GL_MODELVIEW);
    glPushMatrix();
    glLoadIdentity();
    glTranslatef(sx, sy, 0);
    /* White body as a fan around an inner point, then a black outline */
    glColor4f(1, 1, 1, 1);
    glBegin(GL_TRIANGLE_FAN);
    glVertex2f(4, 10);
    for (int i = 0; i < 7; i++)
        glVertex2f(arrow[i * 2], arrow[i * 2 + 1]);
    glVertex2f(arrow[0], arrow[1]);
    glEnd();
    glColor4f(0, 0, 0, 1);
    glBegin(GL_LINE_LOOP);
    for (int i = 0; i < 7; i++)
        glVertex2f(arrow[i * 2], arrow[i * 2 + 1]);
    glEnd();
    glPopMatrix();
    glMatrixMode(GL_PROJECTION);
    glPopMatrix();
    glMatrixMode(GL_MODELVIEW);
    glViewport(vp[0], vp[1], vp[2], vp[3]);
    if (scissor)
        glEnable(GL_SCISSOR_TEST);
    if (depth)
        glEnable(GL_DEPTH_TEST);
    tex_apply();
}

/* Draws a sprite from an engine texture (the game's gauntlet cursor) at virtual x, y, size w x h. */
void vr_draw_sprite(unsigned tex, float u1, float v1, float u2, float v2, float x, float y, float w, float h)
{
    float x1 = x * g_sx, y1 = y * g_sy, x2 = (x + w) * g_sx, y2 = (y + h) * g_sy;
    GLint vp[4];
    GLboolean scissor = glIsEnabled(GL_SCISSOR_TEST), depth = glIsEnabled(GL_DEPTH_TEST);
    glGetIntegerv(GL_VIEWPORT, vp);
    glViewport(0, 0, SCREEN_W, SCREEN_H);
    glDisable(GL_SCISSOR_TEST);
    glDisable(GL_DEPTH_TEST);
    glEnable(GL_BLEND);
    glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
    glBindTexture(GL_TEXTURE_2D, tex);
    glEnable(GL_TEXTURE_2D);
    glMatrixMode(GL_PROJECTION);
    glPushMatrix();
    glLoadIdentity();
    glOrtho(0, SCREEN_W, SCREEN_H, 0, -1, 1);
    glMatrixMode(GL_MODELVIEW);
    glPushMatrix();
    glLoadIdentity();
    glColor4f(1, 1, 1, 1);
    glBegin(GL_QUADS);
    glTexCoord2f(u1, v1); glVertex2f(x1, y1);
    glTexCoord2f(u2, v1); glVertex2f(x2, y1);
    glTexCoord2f(u2, v2); glVertex2f(x2, y2);
    glTexCoord2f(u1, v2); glVertex2f(x1, y2);
    glEnd();
    glPopMatrix();
    glMatrixMode(GL_PROJECTION);
    glPopMatrix();
    glMatrixMode(GL_MODELVIEW);
    glViewport(vp[0], vp[1], vp[2], vp[3]);
    if (scissor)
        glEnable(GL_SCISSOR_TEST);
    if (depth)
        glEnable(GL_DEPTH_TEST);
    glBindTexture(GL_TEXTURE_2D, g_tex_bound[g_unit]);
    tex_apply();
}

void vr_gl_swap(void)
{
    vglSwapBuffers(GL_FALSE);
}

/* Input snapshot in virtual screen coordinates. */
typedef struct {
    int touches;     /* front touch points (0..2) */
    float x0, y0, x1, y1;
    unsigned buttons; /* SCE_CTRL_* bits held */
    int lx, ly, rx, ry;
    int back_touches; /* rear touch points (0..2) */
    float bx, by;     /* first rear point, virtual screen scale */
} vr_input;

void vr_input_poll(vr_input *in)
{
    SceTouchData t;
    SceCtrlData c;
    memset(in, 0, sizeof(*in));
    if (sceTouchPeek(SCE_TOUCH_PORT_FRONT, &t, 1) > 0) {
        in->touches = t.reportNum > 2 ? 2 : t.reportNum;
        if (in->touches > 0) {
            in->x0 = t.report[0].x * (float)g_vw / TOUCH_W;
            in->y0 = t.report[0].y * (float)g_vh / TOUCH_H;
        }
        if (in->touches > 1) {
            in->x1 = t.report[1].x * (float)g_vw / TOUCH_W;
            in->y1 = t.report[1].y * (float)g_vh / TOUCH_H;
        }
    }
    if (sceTouchPeek(SCE_TOUCH_PORT_BACK, &t, 1) > 0) {
        in->back_touches = t.reportNum > 2 ? 2 : t.reportNum;
        if (in->back_touches > 0) {
            /* Rear panel spans the same width as the front one, fewer rows: same scale keeps it 1:1 */
            in->bx = t.report[0].x * (float)g_vw / TOUCH_W;
            in->by = t.report[0].y * (float)g_vh / TOUCH_H;
        }
    }
    if (sceCtrlPeekBufferPositive(0, &c, 1) > 0) {
        in->buttons = c.buttons;
        in->lx = c.lx;
        in->ly = c.ly;
        in->rx = c.rx;
        in->ry = c.ry;
    }
}

/* Debug: saves the current back buffer as a 24-bit BMP. */
void vr_gl_screenshot(const char *path)
{
    static unsigned char px[SCREEN_W * SCREEN_H * 4];
    glReadPixels(0, 0, SCREEN_W, SCREEN_H, GL_RGBA, GL_UNSIGNED_BYTE, px);
    SceUID fd = sceIoOpen(path, SCE_O_WRONLY | SCE_O_CREAT | SCE_O_TRUNC, 0777);
    if (fd < 0)
        return;
    int row = SCREEN_W * 3, size = 54 + row * SCREEN_H;
    unsigned char h[54] = {'B', 'M'};
    *(int *)(h + 2) = size;
    *(int *)(h + 10) = 54;
    *(int *)(h + 14) = 40;
    *(int *)(h + 18) = SCREEN_W;
    *(int *)(h + 22) = SCREEN_H; /* bottom-up, same as glReadPixels */
    *(short *)(h + 26) = 1;
    *(short *)(h + 28) = 24;
    sceIoWrite(fd, h, 54);
    static unsigned char line[SCREEN_W * 3];
    for (int y = 0; y < SCREEN_H; y++) {
        for (int x = 0; x < SCREEN_W; x++) {
            unsigned char *s = px + (y * SCREEN_W + x) * 4;
            line[x * 3] = s[2];
            line[x * 3 + 1] = s[1];
            line[x * 3 + 2] = s[0];
        }
        sceIoWrite(fd, line, row);
    }
    sceIoClose(fd);
    sceClibPrintf("[gl] screenshot %s\n", path);
}
