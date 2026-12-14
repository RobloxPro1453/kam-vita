/* KaM Remake Vita - graphics and input host (C side).
 *
 * The engine renders into a virtual screen (like the Android port, which uses a
 * fixed-size surface that the display scaler stretches). Here glViewport and
 * glScissor are wrapped so the virtual size maps onto the 960x544 framebuffer.
 * GL entry points reach dglOpenGL through dlsym() (port/rt/vitahost.c), which
 * asks vr_gl_lookup() below.
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later */
#include <stdio.h>
#include <math.h>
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

/* ---- Immediate-mode batcher ----
 * KaM draws every sprite and UI element as its own glBegin(GL_QUADS)..glEnd. In vitaGL each
 * glEnd is a full draw call (shader pick, uniforms, GXM draw), thousands per frame. Here
 * independent primitives (quads, triangles, lines, points) are recorded instead, and drawn as
 * one glBegin..glEnd when anything else touches GL state. Every other GL entry point reaches
 * vitaGL through a thunk (gl_thunks.S) that flushes first, so draw order and state are exactly
 * as the engine issued them. Strips, fans and loops pass straight through. */
typedef struct { float x, y, z, s, t, r, g, b, a, s1, t1, nx, ny, nz; } bvert;
#define BATCH_MAX 16384
static bvert g_bv[BATCH_MAX];
int vr_batch_n;                       /* pending vertices (read by the thunks) */
static GLenum g_bmode;                /* primitive of the pending vertices */
static int g_bmulti, g_bnormal;       /* pending vertices use texcoord set 1 / normals */
static GLenum g_bmulti_unit;
static int g_in_begin;                /* 0 = outside, 1 = recording, 2 = pass-through */
static int g_prim_start;              /* first vertex of the open glBegin */
static float g_cs = 0, g_ct = 0, g_cr = 1, g_cg = 1, g_cb = 1, g_ca = 1;
static float g_cs1 = 0, g_ct1 = 0, g_cnx = 0, g_cny = 0, g_cnz = 1;
static int g_mv_ident;               /* defined with the shadow modelview below */
static GLenum g_matmode;
static unsigned g_draws, g_draws_saved; /* glEnd draw calls issued / avoided (stats) */

void *vr_thunk_target[1024];
extern void *vr_thunk_entry[];
extern int vr_thunk_count;
static int g_thunks_used;

void vr_batch_flush(void)
{
    if (!vr_batch_n)
        return;
    int n = vr_batch_n;
    vr_batch_n = 0; /* before any GL call: the GL calls below are direct, not thunked */
    /* Vertices are in eye space: draw them with an identity modelview */
    int ident = g_mv_ident;
    if (!ident) {
        if (g_matmode != GL_MODELVIEW)
            glMatrixMode(GL_MODELVIEW);
        glPushMatrix();
        glLoadIdentity();
    }
    glBegin(g_bmode);
    for (int i = 0; i < n; i++) {
        const bvert *v = &g_bv[i];
        glColor4f(v->r, v->g, v->b, v->a);
        glTexCoord2f(v->s, v->t);
        if (g_bmulti)
            glMultiTexCoord2f(g_bmulti_unit, v->s1, v->t1);
        if (g_bnormal)
            glNormal3f(v->nx, v->ny, v->nz);
        glVertex3f(v->x, v->y, v->z);
    }
    glEnd();
    if (!ident) {
        glPopMatrix();
        if (g_matmode != GL_MODELVIEW)
            glMatrixMode(g_matmode);
    }
    g_draws++;
    g_bmulti = g_bnormal = 0;
    /* Current attributes as the engine left them (later array draws may use them) */
    glColor4f(g_cr, g_cg, g_cb, g_ca);
    glTexCoord2f(g_cs, g_ct);
}

/* Batch ends caused by our own wrappers (name -> count) */
static const char *g_wr_name[32];
static unsigned g_wr_count[32];
static void bflush(const char *why)
{
    if (!vr_batch_n)
        return;
    for (int i = 0; i < 32; i++)
        if (g_wr_name[i] == why || !g_wr_name[i]) {
            g_wr_name[i] = why;
            g_wr_count[i]++;
            break;
        }
    vr_batch_flush();
}

/* Why batches end: per thunk slot, for the log (vr_batch_report) */
static const char *g_thunk_name[1024];
static unsigned g_flush_by[1024];

void vr_batch_flush_thunk(void **slot)
{
    int i = slot - vr_thunk_target;
    if (vr_batch_n && i >= 0 && i < 1024)
        g_flush_by[i]++;
    vr_batch_flush();
}

void vr_batch_report(void)
{
    char line[256];
    int len = 0;
    for (int k = 0; k < 5; k++) {
        int best = -1;
        for (int i = 0; i < g_thunks_used; i++)
            if (g_flush_by[i] && (best < 0 || g_flush_by[i] > g_flush_by[best]))
                best = i;
        if (best < 0)
            break;
        len += snprintf(line + len, sizeof(line) - len, " %s=%u", g_thunk_name[best], g_flush_by[best]);
        g_flush_by[best] = 0;
    }
    memset(g_flush_by, 0, sizeof(g_flush_by));
    for (int i = 0; i < 32 && g_wr_name[i]; i++)
        if (g_wr_count[i] && len < 200) {
            len += snprintf(line + len, sizeof(line) - len, " %s=%u", g_wr_name[i], g_wr_count[i]);
            g_wr_count[i] = 0;
        }
    if (len)
        sceClibPrintf("[gl] batch breaks:%s\n", line);
}

/* Shadow modelview: recorded vertices are stored in eye space, so the UI's per-element
 * glPushMatrix / glTranslatef / glPopMatrix no longer end a batch. Flush draws them with an
 * identity modelview. Projection changes still flush. */
typedef struct { float m[16]; } mat4;
#define MV_DEPTH 32
static mat4 g_mv[MV_DEPTH];
static int g_mv_top;
static int g_mv_ident = 1;          /* g_mv[g_mv_top] is identity */
static GLenum g_matmode = GL_MODELVIEW;

static void mat_identity(mat4 *a)
{
    memset(a, 0, sizeof(*a));
    a->m[0] = a->m[5] = a->m[10] = a->m[15] = 1;
}

/* a = a * b (column major, like GL) */
static void mat_mul(mat4 *a, const float *b)
{
    mat4 r;
    for (int c = 0; c < 4; c++)
        for (int rr = 0; rr < 4; rr++)
            r.m[c * 4 + rr] = a->m[0 * 4 + rr] * b[c * 4 + 0] + a->m[1 * 4 + rr] * b[c * 4 + 1] +
                              a->m[2 * 4 + rr] * b[c * 4 + 2] + a->m[3 * 4 + rr] * b[c * 4 + 3];
    *a = r;
}

static void mv_changed(void)
{
    const float *m = g_mv[g_mv_top].m;
    g_mv_ident = m[0] == 1 && m[1] == 0 && m[2] == 0 && m[3] == 0 && m[4] == 0 && m[5] == 1 && m[6] == 0 &&
                 m[7] == 0 && m[8] == 0 && m[9] == 0 && m[10] == 1 && m[11] == 0 && m[12] == 0 &&
                 m[13] == 0 && m[14] == 0 && m[15] == 1;
}

static int batchable(GLenum mode)
{
    return mode == GL_QUADS || mode == GL_TRIANGLES || mode == GL_LINES || mode == GL_POINTS;
}

static void b_vertex(float x, float y, float z)
{
    if (g_in_begin == 2) {
        glVertex3f(x, y, z);
        return;
    }
    if (vr_batch_n >= BATCH_MAX) {
        /* Buffer full in the middle of a primitive: draw the finished ones, keep the open one */
        int keep = vr_batch_n - g_prim_start;
        bvert tmp[4];
        if (keep > 4) keep = 4;
        memcpy(tmp, &g_bv[vr_batch_n - keep], keep * sizeof(bvert));
        vr_batch_n -= keep;
        bflush("vertex");
        memcpy(g_bv, tmp, keep * sizeof(bvert));
        vr_batch_n = keep;
        g_prim_start = 0;
    }
    bvert *v = &g_bv[vr_batch_n++];
    if (g_mv_ident) {
        v->x = x; v->y = y; v->z = z;
    } else {
        const float *m = g_mv[g_mv_top].m;
        v->x = m[0] * x + m[4] * y + m[8] * z + m[12];
        v->y = m[1] * x + m[5] * y + m[9] * z + m[13];
        v->z = m[2] * x + m[6] * y + m[10] * z + m[14];
    }
    v->s = g_cs; v->t = g_ct;
    v->r = g_cr; v->g = g_cg; v->b = g_cb; v->a = g_ca;
    v->s1 = g_cs1; v->t1 = g_ct1;
    v->nx = g_cnx; v->ny = g_cny; v->nz = g_cnz;
}

static void b_glBegin(GLenum mode)
{
    if (batchable(mode)) {
        if (vr_batch_n && mode != g_bmode)
            bflush("glBegin");
        g_bmode = mode;
        g_in_begin = 1;
        g_prim_start = vr_batch_n;
    } else {
        bflush("glBegin");
        g_in_begin = 2;
        glBegin(mode);
    }
}

static void b_glEnd(void)
{
    if (g_in_begin == 2)
        glEnd();
    else if (g_in_begin == 1 && vr_batch_n > g_prim_start)
        g_draws_saved++;
    g_in_begin = 0;
    if (vr_batch_n > BATCH_MAX - 64)
        bflush("glEnd");
}

static void set_color(float r, float g, float b, float a)
{
    g_cr = r; g_cg = g; g_cb = b; g_ca = a;
    if (g_in_begin == 0)
        glColor4f(r, g, b, a); /* current color for non-batched (array / VBO) draws */
    else if (g_in_begin == 2)
        glColor4f(r, g, b, a);
}

static void b_glColor4f(GLfloat r, GLfloat g, GLfloat b, GLfloat a) { set_color(r, g, b, a); }
static void b_glColor3f(GLfloat r, GLfloat g, GLfloat b) { set_color(r, g, b, 1); }
static void b_glColor4ub(GLubyte r, GLubyte g, GLubyte b, GLubyte a)
{
    set_color(r / 255.0f, g / 255.0f, b / 255.0f, a / 255.0f);
}
static void b_glColor3ub(GLubyte r, GLubyte g, GLubyte b) { set_color(r / 255.0f, g / 255.0f, b / 255.0f, 1); }
static void b_glColor4ubv(const GLubyte *c) { set_color(c[0] / 255.0f, c[1] / 255.0f, c[2] / 255.0f, c[3] / 255.0f); }
static void b_glColor4fv(const GLfloat *c) { set_color(c[0], c[1], c[2], c[3]); }
static void b_glColor3fv(const GLfloat *c) { set_color(c[0], c[1], c[2], 1); }

static void set_tex(float s, float t)
{
    g_cs = s; g_ct = t;
    if (g_in_begin != 1)
        glTexCoord2f(s, t);
}
static void b_glTexCoord2f(GLfloat s, GLfloat t) { set_tex(s, t); }
static void b_glTexCoord2fv(const GLfloat *v) { set_tex(v[0], v[1]); }
static void b_glTexCoord1f(GLfloat s) { set_tex(s, 0); }

static void b_glMultiTexCoord2f(GLenum unit, GLfloat s, GLfloat t)
{
    if (unit == GL_TEXTURE0) {
        set_tex(s, t);
        return;
    }
    if (g_in_begin == 1) {
        g_bmulti = 1; /* one extra texcoord unit per batch (KaM only uses GL_TEXTURE1) */
        g_bmulti_unit = unit;
    } else
        glMultiTexCoord2f(unit, s, t);
    g_cs1 = s; g_ct1 = t;
}

static void b_glNormal3fv(const GLfloat *n)
{
    g_cnx = n[0]; g_cny = n[1]; g_cnz = n[2];
    if (g_in_begin == 1)
        g_bnormal = 1;
    else
        glNormal3f(n[0], n[1], n[2]);
}

static void b_glVertex2f(GLfloat x, GLfloat y) { b_vertex(x, y, 0); }
static void b_glVertex2d(GLdouble x, GLdouble y) { b_vertex((float)x, (float)y, 0); }
static void b_glVertex2i(GLint x, GLint y) { b_vertex((float)x, (float)y, 0); }
static void b_glVertex3f(GLfloat x, GLfloat y, GLfloat z) { b_vertex(x, y, z); }
static void b_glVertex3fv(const GLfloat *v) { b_vertex(v[0], v[1], v[2]); }
static void b_glVertex2fv(const GLfloat *v) { b_vertex(v[0], v[1], 0); }

static void b_glMatrixMode(GLenum mode)
{
    g_matmode = mode;
    glMatrixMode(mode);
}

/* Modelview ops only update the shadow (and vitaGL, for non-batched draws); other matrix
 * stacks affect recorded vertices, so they end the batch. */
#define MV_OP(body) \
    if (g_matmode != GL_MODELVIEW) { bflush("matrix"); body; return; }
static void b_glPushMatrix(void)
{
    MV_OP(glPushMatrix())
    if (g_mv_top < MV_DEPTH - 1) {
        g_mv[g_mv_top + 1] = g_mv[g_mv_top];
        g_mv_top++;
    }
    glPushMatrix();
}
static void b_glPopMatrix(void)
{
    MV_OP(glPopMatrix())
    if (g_mv_top > 0)
        g_mv_top--;
    mv_changed();
    glPopMatrix();
}
static void b_glLoadIdentity(void)
{
    MV_OP(glLoadIdentity())
    mat_identity(&g_mv[g_mv_top]);
    g_mv_ident = 1;
    glLoadIdentity();
}
static void b_glTranslatef(GLfloat x, GLfloat y, GLfloat z)
{
    MV_OP(glTranslatef(x, y, z))
    float *m = g_mv[g_mv_top].m;
    m[12] += m[0] * x + m[4] * y + m[8] * z;
    m[13] += m[1] * x + m[5] * y + m[9] * z;
    m[14] += m[2] * x + m[6] * y + m[10] * z;
    m[15] += m[3] * x + m[7] * y + m[11] * z;
    mv_changed();
    glTranslatef(x, y, z);
}
static void b_glTranslated(GLdouble x, GLdouble y, GLdouble z) { b_glTranslatef((float)x, (float)y, (float)z); }
static void b_glScalef(GLfloat x, GLfloat y, GLfloat z)
{
    MV_OP(glScalef(x, y, z))
    float *m = g_mv[g_mv_top].m;
    for (int i = 0; i < 4; i++) {
        m[i] *= x;
        m[4 + i] *= y;
        m[8 + i] *= z;
    }
    mv_changed();
    glScalef(x, y, z);
}
static void b_glScaled(GLdouble x, GLdouble y, GLdouble z) { b_glScalef((float)x, (float)y, (float)z); }
static void b_glRotatef(GLfloat a, GLfloat x, GLfloat y, GLfloat z)
{
    MV_OP(glRotatef(a, x, y, z))
    float l = sqrtf(x * x + y * y + z * z);
    if (l > 0) { x /= l; y /= l; z /= l; }
    float c = cosf(a * 3.14159265f / 180), sn = sinf(a * 3.14159265f / 180), t = 1 - c;
    float r[16] = {x * x * t + c,     y * x * t + z * sn, x * z * t - y * sn, 0,
                   x * y * t - z * sn, y * y * t + c,     y * z * t + x * sn, 0,
                   x * z * t + y * sn, y * z * t - x * sn, z * z * t + c,     0,
                   0, 0, 0, 1};
    mat_mul(&g_mv[g_mv_top], r);
    mv_changed();
    glRotatef(a, x, y, z);
}
static void b_glRotated(GLdouble a, GLdouble x, GLdouble y, GLdouble z) { b_glRotatef((float)a, (float)x, (float)y, (float)z); }
static void b_glMultMatrixf(const GLfloat *b)
{
    MV_OP(glMultMatrixf(b))
    mat_mul(&g_mv[g_mv_top], b);
    mv_changed();
    glMultMatrixf(b);
}
static void b_glLoadMatrixf(const GLfloat *b)
{
    MV_OP(glLoadMatrixf(b))
    memcpy(g_mv[g_mv_top].m, b, sizeof(float) * 16);
    mv_changed();
    glLoadMatrixf(b);
}

/* Redundant state calls (the UI sets them for every element) */
static GLenum g_bf_src = (GLenum)-1, g_bf_dst = (GLenum)-1;
static void b_glBlendFunc(GLenum src, GLenum dst)
{
    if (src == g_bf_src && dst == g_bf_dst)
        return;
    bflush("glBlendFunc");
    g_bf_src = src; g_bf_dst = dst;
    glBlendFunc(src, dst);
}
static GLfloat g_line_w = -1, g_point_s = -1;
static void b_glLineWidth(GLfloat w)
{
    if (w == g_line_w)
        return;
    bflush("glLineWidth");
    g_line_w = w;
    glLineWidth(w);
}
static void b_glPointSize(GLfloat w)
{
    if (w == g_point_s)
        return;
    bflush("glPointSize");
    g_point_s = w;
    glPointSize(w);
}
static GLenum g_af_func = (GLenum)-1;
static GLfloat g_af_ref = -1;
static void b_glAlphaFunc(GLenum func, GLfloat ref)
{
    if (func == g_af_func && ref == g_af_ref)
        return;
    bflush("glAlphaFunc");
    g_af_func = func; g_af_ref = ref;
    glAlphaFunc(func, ref);
}

/* glPopAttrib restores blend / line / point / alpha state behind the caches */
static void state_cache_reset(void)
{
    g_bf_src = g_bf_dst = (GLenum)-1;
    g_line_w = g_point_s = -1;
    g_af_func = (GLenum)-1;
}
static void b_glPopAttrib(void)
{
    bflush("glPopAttrib");
    glPopAttrib();
    state_cache_reset();
}

/* Profiling slots (us), filled by the engine: 0 = game ticks, 1 = render */
static long long g_prof[4];
void vr_prof_add(int slot, long long us) { if (slot >= 0 && slot < 4) g_prof[slot] += us; }
long long vr_prof_take(int slot)
{
    long long v = g_prof[slot];
    g_prof[slot] = 0;
    return v;
}

/* Draw calls per frame (glEnd draws issued / glEnd calls merged away), reset on read */
void vr_batch_stats(unsigned *draws, unsigned *saved)
{
    *draws = g_draws;
    *saved = g_draws_saved;
    g_draws = g_draws_saved = 0;
}

static void w_glViewport(GLint x, GLint y, GLsizei w, GLsizei h)
{
    bflush("glViewport");
    glViewport((GLint)(x * g_sx), (GLint)(y * g_sy), (GLsizei)(w * g_sx + 0.5f), (GLsizei)(h * g_sy + 0.5f));
}

static void w_glScissor(GLint x, GLint y, GLsizei w, GLsizei h)
{
    bflush("glScissor");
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

static int g_tex_hw[MAX_UNITS] = {-1, -1, -1, -1}; /* GL_TEXTURE_2D as last sent to vitaGL */

static int tex_effective(void)
{
    return g_tex_wanted[g_unit] && g_tex_bound[g_unit];
}

static void tex_apply(void)
{
    int on = tex_effective();
    if (g_unit < MAX_UNITS) {
        if (g_tex_hw[g_unit] == on)
            return;
        g_tex_hw[g_unit] = on;
    }
    if (on)
        glEnable(GL_TEXTURE_2D);
    else
        glDisable(GL_TEXTURE_2D);
}

/* For code that switches GL_TEXTURE_2D behind tex_apply's back */
static void tex_invalidate(void)
{
    if (g_unit < MAX_UNITS)
        g_tex_hw[g_unit] = -1;
}

/* UI clipping (list boxes, column boxes, memo text) uses 4 user clip planes, always axis
 * aligned: planes 0/1 bound x, 2/3 bound y. vitaGL's clip-plane shader path drew nothing on
 * the real Vita (map names in Single Player were missing; Vita3K was fine). Emulated here with
 * the scissor test: hardware clipping, no shader variant, no per-fragment discard. */
static int g_clip_on[4];
static float g_clip_bound[4]; /* eye-space x (planes 0, 1) or y (planes 2, 3) */
static int g_clip_lower[4];   /* 1: keep >= bound, 0: keep <= bound */

static void clip_apply(void)
{
    float x1 = 0, x2 = (float)g_vw, y1 = 0, y2 = (float)g_vh;
    int any = 0;
    for (int i = 0; i < 4; i++) {
        if (!g_clip_on[i])
            continue;
        any = 1;
        float b = g_clip_bound[i];
        if (i < 2) {
            if (g_clip_lower[i]) { if (b > x1) x1 = b; } else { if (b < x2) x2 = b; }
        } else {
            if (g_clip_lower[i]) { if (b > y1) y1 = b; } else { if (b < y2) y2 = b; }
        }
    }
    if (!any) {
        glDisable(GL_SCISSOR_TEST);
        return;
    }
    if (x2 < x1) x2 = x1;
    if (y2 < y1) y2 = y1;
    /* Virtual top-down -> window bottom-up pixels */
    int sx1 = (int)(x1 * g_sx), sx2 = (int)(x2 * g_sx + 0.999f);
    int sy1 = (int)((g_vh - y2) * g_sy), sy2 = (int)((g_vh - y1) * g_sy + 0.999f);
    glScissor(sx1, sy1, sx2 - sx1, sy2 - sy1);
    glEnable(GL_SCISSOR_TEST);
}

static void w_glClipPlane(GLenum plane, const GLdouble *eq)
{
    bflush("glClipPlane");
    int i = plane - GL_CLIP_PLANE0;
    if (i < 0 || i > 3)
        return;
    /* Plane a*x + b*y + d >= 0 in object space; the UI only translates/scales the modelview */
    GLfloat m[16];
    glGetFloatv(GL_MODELVIEW_MATRIX, m);
    if (eq[0] != 0) {
        float b = (float)(-eq[3] / eq[0]);
        g_clip_bound[i] = m[0] * b + m[12];
        g_clip_lower[i] = (eq[0] > 0) == (m[0] > 0);
    } else if (eq[1] != 0) {
        float b = (float)(-eq[3] / eq[1]);
        g_clip_bound[i] = m[5] * b + m[13];
        g_clip_lower[i] = (eq[1] > 0) == (m[5] > 0);
    }
    if (g_clip_on[i])
        clip_apply();
}

static void w_glEnable(GLenum cap)
{
    if (cap == GL_TEXTURE_2D && g_unit < MAX_UNITS) {
        /* Frequent and usually redundant: only a real change ends the batch */
        g_tex_wanted[g_unit] = GL_TRUE;
        if (tex_effective() != g_tex_hw[g_unit]) {
            bflush("tex2d on");
            tex_apply();
        }
        return;
    }
    bflush("glEnable");
    if (cap >= GL_CLIP_PLANE0 && cap <= GL_CLIP_PLANE0 + 3) {
        g_clip_on[cap - GL_CLIP_PLANE0] = 1;
        clip_apply();
    } else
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
        if (tex_effective() != g_tex_hw[g_unit]) {
            bflush("tex2d off");
            tex_apply();
        }
        return;
    }
    bflush("glDisable");
    if (cap >= GL_CLIP_PLANE0 && cap <= GL_CLIP_PLANE0 + 3) {
        g_clip_on[cap - GL_CLIP_PLANE0] = 0;
        clip_apply();
    } else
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
    bflush("glTexParameteri");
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
    if (target == GL_TEXTURE_2D && g_unit < MAX_UNITS && tex == g_tex_bound[g_unit] && tex &&
        (tex >= MAX_TEX || g_filt_mode[tex] == g_scaled))
        return; /* already bound: keep the batch going */
    bflush("glBindTexture");
    glBindTexture(target, tex);
    if (target == GL_TEXTURE_2D && g_unit < MAX_UNITS) {
        g_tex_bound[g_unit] = tex;
        filter_sync(tex);
        tex_apply();
    }
}

static void w_glActiveTexture(GLenum unit)
{
    bflush("glActiveTexture");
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
    bflush("glTexImage2D");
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
    if (!strcmp(name, "glClipPlane"))
        return (void *)w_glClipPlane;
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
    static const struct { const char *n; void *f; } batch[] = {
        {"glBegin", (void *)b_glBegin}, {"glEnd", (void *)b_glEnd},
        {"glVertex2f", (void *)b_glVertex2f}, {"glVertex2d", (void *)b_glVertex2d},
        {"glVertex2i", (void *)b_glVertex2i}, {"glVertex3f", (void *)b_glVertex3f},
        {"glVertex3fv", (void *)b_glVertex3fv}, {"glVertex2fv", (void *)b_glVertex2fv},
        {"glColor4f", (void *)b_glColor4f}, {"glColor3f", (void *)b_glColor3f},
        {"glColor4ub", (void *)b_glColor4ub}, {"glColor3ub", (void *)b_glColor3ub},
        {"glColor4ubv", (void *)b_glColor4ubv}, {"glColor4fv", (void *)b_glColor4fv},
        {"glColor3fv", (void *)b_glColor3fv},
        {"glTexCoord2f", (void *)b_glTexCoord2f}, {"glTexCoord2fv", (void *)b_glTexCoord2fv},
        {"glTexCoord1f", (void *)b_glTexCoord1f},
        {"glMultiTexCoord2f", (void *)b_glMultiTexCoord2f}, {"glMultiTexCoord2fARB", (void *)b_glMultiTexCoord2f},
        {"glNormal3fv", (void *)b_glNormal3fv},
        {"glMatrixMode", (void *)b_glMatrixMode}, {"glPushMatrix", (void *)b_glPushMatrix},
        {"glPopMatrix", (void *)b_glPopMatrix}, {"glLoadIdentity", (void *)b_glLoadIdentity},
        {"glTranslatef", (void *)b_glTranslatef}, {"glTranslated", (void *)b_glTranslated},
        {"glScalef", (void *)b_glScalef}, {"glScaled", (void *)b_glScaled},
        {"glRotatef", (void *)b_glRotatef}, {"glRotated", (void *)b_glRotated},
        {"glMultMatrixf", (void *)b_glMultMatrixf}, {"glLoadMatrixf", (void *)b_glLoadMatrixf},
        {"glBlendFunc", (void *)b_glBlendFunc}, {"glLineWidth", (void *)b_glLineWidth},
        {"glPointSize", (void *)b_glPointSize}, {"glAlphaFunc", (void *)b_glAlphaFunc},
        {"glPopAttrib", (void *)b_glPopAttrib},
    };
    for (unsigned i = 0; i < sizeof(batch) / sizeof(batch[0]); i++)
        if (!strcmp(name, batch[i].n))
            return batch[i].f;
    void *p = vglGetProcAddress(name);
    if (p) {
        /* Same function asked twice (e.g. glFoo and glFooARB): reuse its thunk */
        for (int i = 0; i < g_thunks_used; i++)
            if (vr_thunk_target[i] == p)
                return vr_thunk_entry[i];
        if (g_thunks_used < vr_thunk_count) {
            vr_thunk_target[g_thunks_used] = p;
            g_thunk_name[g_thunks_used] = name;
            return vr_thunk_entry[g_thunks_used++];
        }
        sceClibPrintf("[gl] out of thunks at %s, batching disabled for it\n", name);
        return p;
    }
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

/* Clock levels for the power governor (km_vitamain.pas): CPU / bus / GPU / GPU crossbar MHz */
static const int CLK_CPU[3] = {222, 333, 444}, CLK_BUS[3] = {111, 166, 222},
                 CLK_GPU[3] = {111, 166, 166}, CLK_XBAR[3] = {111, 111, 166};
/* GPU tops out at 166 MHz: real-Vita logs show the swap waiting 0.2 ms at 222 MHz (the GPU idles,
   the CPU is the limit), so the extra GPU clock only cost battery. If the swap time grows in
   kam.log, raise it back. */
static int g_clk_level = -1;
static volatile int g_clk_boost;

void vr_clock_level(int l)
{
    if (l < 0) l = 0;
    if (l > 2) l = 2;
    if (l == g_clk_level)
        return;
    g_clk_level = l;
    scePowerSetArmClockFrequency(CLK_CPU[l]);
    scePowerSetBusClockFrequency(CLK_BUS[l]);
    scePowerSetGpuClockFrequency(CLK_GPU[l]);
    scePowerSetGpuXbarClockFrequency(CLK_XBAR[l]);
}

/* Loading started (engine callback): full clocks now, the governor holds them a while */
void vr_clock_boost(void)
{
    vr_clock_level(2);
    g_clk_boost = 1;
}

int vr_clock_take_boost(void)
{
    int b = g_clk_boost;
    g_clk_boost = 0;
    return b;
}

/* Sleeps (lets the CPU idle: saves battery when the frame rate is capped). */
void vr_sleep_us(int us)
{
    if (us > 0)
        sceKernelDelayThread(us);
}

/* Sleeps up to us microseconds in 4 ms slices and wakes early when a button, a stick or a touch
   changes, so the first input after an idle (15 fps) spell is not held back by the frame cap. */
void vr_sleep_input_us(int us)
{
    /* Only a CHANGE wakes it: a held stick or a resting finger must not uncap the frame rate
       (that burnt the battery at 40-50 fps in round 8). */
    SceCtrlData c0, c;
    SceTouchData t;
    int f0 = 0, b0 = 0;
    if (us <= 0)
        return;
    sceCtrlPeekBufferPositiveExt2(0, &c0, 1);
    if (sceTouchPeek(SCE_TOUCH_PORT_FRONT, &t, 1) > 0) f0 = t.reportNum;
    if (sceTouchPeek(SCE_TOUCH_PORT_BACK, &t, 1) > 0) b0 = t.reportNum;
    while (us > 0) {
        int slice = us < 4000 ? us : 4000;
        sceKernelDelayThread(slice);
        us -= slice;
        if (sceCtrlPeekBufferPositiveExt2(0, &c, 1) > 0) {
            if (c.buttons != c0.buttons || abs((int)c.lx - c0.lx) > 40 || abs((int)c.ly - c0.ly) > 40
                || abs((int)c.rx - c0.rx) > 40 || abs((int)c.ry - c0.ry) > 40)
                return;
        }
        if (sceTouchPeek(SCE_TOUCH_PORT_FRONT, &t, 1) > 0 && t.reportNum != f0)
            return;
        if (sceTouchPeek(SCE_TOUCH_PORT_BACK, &t, 1) > 0 && t.reportNum != b0)
            return;
    }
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
    mat_identity(&g_mv[0]);
    g_mv_ident = 1;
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
    vr_batch_flush();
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
    tex_invalidate();
    tex_apply();
    state_cache_reset();
    g_matmode = GL_MODELVIEW;
    glColor4f(g_cr, g_cg, g_cb, g_ca);
}

/* Draws a sprite from an engine texture (the game's gauntlet cursor) at virtual x, y, size w x h. */
void vr_draw_sprite(unsigned tex, float u1, float v1, float u2, float v2, float x, float y, float w, float h)
{
    vr_batch_flush();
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
    tex_invalidate();
    tex_apply();
    state_cache_reset();
    g_matmode = GL_MODELVIEW;
    glColor4f(g_cr, g_cg, g_cb, g_ca);
}

void vr_gl_swap(void)
{
    vr_batch_flush();
    vglSwapBuffers(GL_FALSE);
}

/* ---- Boot splash: app0:splash.z (zlib raw RGB 960x544, made by sce_sys/make_images.py)
   with a progress bar, shown while the engine loads instead of a frozen frame. ---- */
static GLuint g_splash_tex;
static int g_splash_on, g_splash_steps, g_splash_total;
static SceUInt64 g_splash_last;

static void splash_load(void)
{
    SceUID fd = sceIoOpen("app0:splash.z", SCE_O_RDONLY, 0);
    if (fd < 0)
        return;
    int len = (int)sceIoLseek(fd, 0, SCE_SEEK_END);
    sceIoLseek(fd, 0, SCE_SEEK_SET);
    unsigned char *z = malloc(len);
    uLongf rawlen = SCREEN_W * SCREEN_H * 3;
    unsigned char *raw = malloc(rawlen);
    if (z && raw && sceIoRead(fd, z, len) == len &&
        uncompress(raw, &rawlen, z, len) == Z_OK && rawlen == SCREEN_W * SCREEN_H * 3) {
        glGenTextures(1, &g_splash_tex);
        glBindTexture(GL_TEXTURE_2D, g_splash_tex);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGB, SCREEN_W, SCREEN_H, 0, GL_RGB, GL_UNSIGNED_BYTE, raw);
    }
    sceIoClose(fd);
    free(z);
    free(raw);
}

static void splash_quad(float x1, float y1, float x2, float y2)
{
    glBegin(GL_QUADS);
    glTexCoord2f(0, 0); glVertex2f(x1, y1);
    glTexCoord2f(1, 0); glVertex2f(x2, y1);
    glTexCoord2f(1, 1); glVertex2f(x2, y2);
    glTexCoord2f(0, 1); glVertex2f(x1, y2);
    glEnd();
}

static void splash_draw(void)
{
    if (!g_splash_tex)
        return;
    float p = g_splash_total > 0 ? (float)g_splash_steps / g_splash_total : 0;
    if (p > 1) p = 1;
    vr_batch_flush();
    GLint vp[4];
    GLboolean scissor = glIsEnabled(GL_SCISSOR_TEST), depth = glIsEnabled(GL_DEPTH_TEST),
              blend = glIsEnabled(GL_BLEND);
    glGetIntegerv(GL_VIEWPORT, vp);
    glViewport(0, 0, SCREEN_W, SCREEN_H);
    glDisable(GL_SCISSOR_TEST);
    glDisable(GL_DEPTH_TEST);
    glDisable(GL_BLEND);
    glMatrixMode(GL_PROJECTION);
    glPushMatrix();
    glLoadIdentity();
    glOrtho(0, SCREEN_W, SCREEN_H, 0, -1, 1);
    glMatrixMode(GL_MODELVIEW);
    glPushMatrix();
    glLoadIdentity();
    glColor4f(1, 1, 1, 1);
    glBindTexture(GL_TEXTURE_2D, g_splash_tex);
    glEnable(GL_TEXTURE_2D);
    splash_quad(0, 0, SCREEN_W, SCREEN_H);
    glDisable(GL_TEXTURE_2D);
    glColor4f(140 / 255.f, 30 / 255.f, 24 / 255.f, 1); /* the "Remake" red */
    splash_quad(280, 440, 280 + 400 * p, 455);
    glPopMatrix();
    glMatrixMode(GL_PROJECTION);
    glPopMatrix();
    glMatrixMode(GL_MODELVIEW);
    glViewport(vp[0], vp[1], vp[2], vp[3]);
    if (scissor) glEnable(GL_SCISSOR_TEST);
    if (depth) glEnable(GL_DEPTH_TEST);
    if (blend) glEnable(GL_BLEND);
    glBindTexture(GL_TEXTURE_2D, g_tex_bound[g_unit]);
    tex_invalidate();
    tex_apply();
    state_cache_reset();
    g_matmode = GL_MODELVIEW;
    glColor4f(g_cr, g_cg, g_cb, g_ca);
    vglSwapBuffers(GL_FALSE);
    g_splash_last = sceKernelGetProcessTimeWide();
}

/* aTotal: loading steps expected (the bar's 100 %) */
void vr_splash_begin(int total)
{
    if (!g_splash_tex)
        splash_load();
    g_splash_on = 1;
    g_splash_steps = 0;
    g_splash_total = total;
    splash_draw();
}

/* Engine loading callback: advance the bar, redraw at most every 40 ms */
void vr_splash_step(void)
{
    if (!g_splash_on) {
        vr_clock_boost(); /* map / save loading after boot */
        return;
    }
    g_splash_steps++;
    if (sceKernelGetProcessTimeWide() - g_splash_last >= 40000)
        splash_draw();
}

void vr_splash_end(void)
{
    if (!g_splash_on)
        return;
    sceClibPrintf("[splash] %d loading steps\n", g_splash_steps);
    g_splash_steps = g_splash_total;
    splash_draw();
    g_splash_on = 0;
    if (g_splash_tex) {
        glDeleteTextures(1, &g_splash_tex);
        g_splash_tex = 0;
    }
}

/* Input snapshot in virtual screen coordinates. */
typedef struct {
    int touches;     /* front touch points (0..2) */
    float x0, y0, x1, y1;
    unsigned buttons; /* SCE_CTRL_* bits held */
    int lx, ly, rx, ry;
    int back_touches; /* rear touch points (0..2) */
    float bx, by;     /* first rear point, virtual screen scale */
    float bx1, by1;   /* second rear point */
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
        if (in->back_touches > 1) {
            in->bx1 = t.report[1].x * (float)g_vw / TOUCH_W;
            in->by1 = t.report[1].y * (float)g_vh / TOUCH_H;
        }
    }
    /* Ext2: also the PS TV controller's L3 / R3 (zoom there: no touch screen, no rear pad) */
    if (sceCtrlPeekBufferPositiveExt2(0, &c, 1) > 0) {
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
    vr_batch_flush();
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
