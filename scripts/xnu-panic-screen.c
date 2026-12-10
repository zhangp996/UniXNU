/* Panic entry and the cave-side trampoline.
 *
 * patch-xnu-entry-probe.py places this code in the kernel's unused padding and
 * redirects panic() and its common panic funnel here.  The renderer itself is
 * normal kernel code - boot_progress_panic_dump() in osfmk/kern/boot_progress.c,
 * brought in by the device repository's zzz-boot-progress.patch - so the panic
 * message, the frame walk, the register block, the kprintf ring tail, the
 * vm_page counters and the USB flush are no longer limited by the few
 * kilobytes of padding that used to hold the whole renderer (the frame walk was
 * dropped when the cave ran out of room, which is why panics arrived as two
 * lines).
 *
 * The panic entry state is handed over in the Darwin arm64 panic() ABI shape:
 *   x0 = panic() format string
 *   x1 = the variadic argument slots (all variadic arguments are on the stack)
 *   x2 = x29 at panic entry, the caller's frame pointer
 *   x3 = the x0..x30 block this trampoline saves
 * panic_trap_to_debugger() hands over the same, with x1 loaded from its
 * va_list pointer.  A kernel without boot_progress_panic_dump (no framebuffer
 * console) keeps the self-contained renderer below instead.
 */
typedef unsigned long u64;
typedef unsigned int u32;
typedef unsigned char u8;

#ifndef FB_PANIC_DUMP
#define FB_PANIC_DUMP 0UL
#endif
#ifndef FB_PANIC_DUMP0
#define FB_PANIC_DUMP0 0
#define FB_PANIC_DUMP1 0
#define FB_PANIC_DUMP2 0
#define FB_PANIC_DUMP3 0
#endif

#define S_(x) #x
#define S(x) S_(x)

#if FB_PANIC_DUMP

/* panic(): keep the stack pointer, which addresses the variadic slots. */
__attribute__((naked, noreturn, section(".text.a_entry"))) void panic_screen (const char *fmt)
{
  __asm__ volatile ("mov x1, sp\n\tb panic_screen_main");
}

/* panic_trap_to_debugger(): its x1 points at the va_list, which is the slot
 * pointer.  Every call path keeps panic_screen_common's exact shape: the
 * patcher verifies the `ldr x1, [x1]; b panic_screen_main` pair. */
__attribute__((naked, noreturn, section(".text.a_common"))) void panic_screen_common (void)
{
  __asm__ volatile ("ldr x1, [x1]\n\tb panic_screen_main");
}

/* Save x0..x30 on the stack (the callee never returns, so the space is ours),
 * pass fmt / variadic slots / caller fp / register block to the kernel
 * renderer and stop.  The renderer address comes from the patcher as four
 * 16-bit chunks so no relocation is needed in the cave. */
__attribute__((naked, noreturn, section(".text.b_main"))) void panic_screen_main (const char *fmt, const void *args)
{
  __asm__ volatile (
    "msr daifset, #15\n"
    "sub sp, sp, #256\n"
    "stp x0, x1, [sp, #0]\n"
    "stp x2, x3, [sp, #16]\n"
    "stp x4, x5, [sp, #32]\n"
    "stp x6, x7, [sp, #48]\n"
    "stp x8, x9, [sp, #64]\n"
    "stp x10, x11, [sp, #80]\n"
    "stp x12, x13, [sp, #96]\n"
    "stp x14, x15, [sp, #112]\n"
    "stp x16, x17, [sp, #128]\n"
    "stp x18, x19, [sp, #144]\n"
    "stp x20, x21, [sp, #160]\n"
    "stp x22, x23, [sp, #176]\n"
    "stp x24, x25, [sp, #192]\n"
    "stp x26, x27, [sp, #208]\n"
    "stp x28, x29, [sp, #224]\n"
    "stp x30, xzr, [sp, #240]\n"
    "mov x2, x29\n"
    "mov x3, sp\n"
    "add x1, sp, #256\n"
    "movz x8, #" S(FB_PANIC_DUMP0) "\n"
    "movk x8, #" S(FB_PANIC_DUMP1) ", lsl #16\n"
    "movk x8, #" S(FB_PANIC_DUMP2) ", lsl #32\n"
    "movk x8, #" S(FB_PANIC_DUMP3) ", lsl #48\n"
    "blr x8\n"
    "1: wfe\n\tb 1b\n");
}

#else /* !FB_PANIC_DUMP: self-contained renderer for kernels without the console */

struct vc_info {
  u32 v_height, v_width, v_depth, v_rowbytes;
  u64 v_baseaddr;
};

#define SCALE   3

extern const u64 gFont[];

/* All state lives on the stack: this code sits in the kernel's read-only text,
 * so a writable global would fault on its first store. */
struct ctx {
  u8  *base;
  u32 rb, w, h, x, y;
  u8  *log;   /* kernel buffer that also receives the formatted message (PANIC_TEXT), 0 = none */
  u32 logn;
};

#ifndef PANIC_TEXT
#define PANIC_TEXT 0UL
#endif
#define PANIC_TEXT_BYTES 2048   /* boot_progress_panic_text: a data abort's message with every register, then the frames */

/* Optional QcomXnuUsbDebug panic tail.  The patcher resolves these from the kernel's
 * symbol table; a kernel without the module compiles them as 0 and skips the calls.
 * The USB flush hooks in debug.c sit at the top of panic_trap_to_debugger, whose first
 * instruction this screen's redirect overwrites, so the renderer owns the final forced
 * flush.  The text formatted here is enqueued into the USB backlog first. */
#ifndef QCOM_USB_FLUSH
#define QCOM_USB_FLUSH 0UL
#endif
#ifndef QCOM_USB_ENQUEUE
#define QCOM_USB_ENQUEUE 0UL
#endif
#ifndef QCOM_USB_REPORT
#define QCOM_USB_REPORT 0UL
#endif

__attribute__((noreturn)) static void park (void)
{
  for (;;) {
    __asm__ volatile ("wfe");
  }
}

static void put (struct ctx *g, u8 c)
{
  const u32 cell = 6 * SCALE, line = 14 * SCALE;
  u32 row, col, dy, dx;

  if (g->log && g->logn < PANIC_TEXT_BYTES - 1 && c >= 9 && c <= 126) {
    g->log[g->logn++] = (c < 32) ? ' ' : c;
    g->log[g->logn] = 0;
  }

  if (c == '\n') {
    g->x = 0;
    g->y += line;
    return;
  }
  if (c == '\t') {
    g->x += 4 * cell;
    return;
  }
  if (c < 32 || c > 126) {
    return;
  }
  if (g->x + cell > g->w) {
    g->x = 0;
    g->y += line;
  }
  if (g->y + line > g->h) {
    return;
  }
  u64 glyph = gFont[c - 32];
  u32 top = (u32)(glyph >> 32), bottom = (u32)glyph;
  for (row = 0; row < 12; row++) {
    u32 data = (row < 6) ? (top >> (row * 5)) : (bottom >> ((row - 6) * 5));
    for (col = 0; col < 5; col++) {
      if ((data >> col) & 1) {
        for (dy = 0; dy < SCALE; dy++) {
          for (dx = 0; dx < SCALE; dx++) {
            *(volatile u32 *)(g->base + (u64)(g->y + row * SCALE + dy) * g->rb + (u64)(g->x + col * SCALE + dx) * 4) = 0xFFFFFFFFu;
          }
        }
      }
    }
  }
  g->x += cell;
}

static void number (struct ctx *g, u64 value, u32 base, u32 width, int zero)
{
  u8  digits[24];
  u32 n = 0, i;

  do {
    u32 d = (u32)(value % base);
    digits[n++] = (u8)(d < 10 ? '0' + d : 'a' + d - 10);
    value /= base;
  } while (value && n < 24);
  for (i = n; i < width; i++) {
    put (g, zero ? '0' : ' ');
  }
  while (n) {
    put (g, digits[--n]);
  }
}

/* Probe each string byte before dereferencing it. Heap strings (process name
 * and exit reason) live outside the linked image. AT performs a hardware
 * translation query only: no table edits, mappings, or exception bypass.
 * Refuse user pointers, translation faults and device-memory attributes. */
static int readable (const char *s, const u64 *args)
{
  u64 a = (u64)s, par;
  (void)args;
  if (a < 0xffff000000000000UL) return 0;
  __asm__ volatile ("at s1e1r, %1; isb; mrs %0, par_el1" : "=r" (par) : "r" (a) : "memory");
  return !(par & 1) && ((par >> 60) != 0);
}

static void format (struct ctx *g, const char *fmt, const u64 *args)
{
  u32 i, used = 0;

  for (i = 0; i < 2000 && fmt[i]; i++) {
    u8 c = (u8)fmt[i];
    if (c != '%') {
      put (g, c);
      continue;
    }
    u32 width = 0;
    int zero = 0, longs = 0;
    c = (u8)fmt[++i];
    if (c == '0') {
      zero = 1;
      c = (u8)fmt[++i];
    }
    while (c >= '0' && c <= '9') {
      width = width * 10 + (c - '0');
      c = (u8)fmt[++i];
    }
    u32 precision = 4000;
    if (c == '.') {
      precision = 0;
      c = (u8)fmt[++i];
      if (c == '*') {
        precision = (u32)args[used++];
        c = (u8)fmt[++i];
      } else {
        while (c >= '0' && c <= '9') {
          if (precision < 4000) precision = precision * 10 + (c - '0');
          c = (u8)fmt[++i];
        }
      }
      if (precision > 4000) precision = 4000;
    }
    if (width > 256) width = 256;
    while (c == 'l' || c == 'z' || c == 'h') {
      longs += (c != 'h');
      c = (u8)fmt[++i];
    }
    if (c == '%') {
      put (g, '%');
      continue;
    }
    if (c == 0) {
      break;
    }
    u64 v = args[used++];
    if (c == 's') {
      const char *s = (const char *)v;
      u32 k;
      for (k = 0; k < precision; k++) {
        if (!readable (s + k, args)) {
          put (g, '<');
          number (g, (u64)(s + k), 16, 0, 0);
          put (g, '>');
          break;
        }
        u8 ch = (u8)s[k];
        if (!ch) break;
        put (g, ch);
      }
    } else if (c == 'x' || c == 'X') {
      number (g, longs ? v : (v & 0xFFFFFFFFu), 16, width, zero);
    } else if (c == 'u' || c == 'd') {
      number (g, longs ? v : (v & 0xFFFFFFFFu), 10, width, zero);
    } else if (c == 'p') {
      put (g, '0');
      put (g, 'x');
      number (g, v, 16, width, zero);
    }
  }
}

static void text (struct ctx *g, const char *s)
{
  while (*s) {
    put (g, (u8)*s++);
  }
}

static void hex (struct ctx *g, const char *label, u64 v)
{
  text (g, label);
  put (g, '0');
  put (g, 'x');
  number (g, v, 16, 16, 1);
}

/* x0 = fmt as for panic(); x1 is set by the stub to the entry stack pointer. */
__attribute__((noreturn, used, section(".text.b_main"))) void panic_screen_main (const char *fmt, const u64 *args)
{
  volatile struct vc_info *v = (volatile struct vc_info *)VINFO;
  struct ctx g;
  u32 row, col, usb_len;
  u8 usb_text[PANIC_TEXT_BYTES];

  __asm__ volatile ("msr daifset, #15");
  g.base = (u8 *)v->v_baseaddr;
  g.rb   = v->v_rowbytes;
  g.w    = v->v_width;
  g.h    = v->v_height;
  if (g.base == 0 || v->v_depth != 32 || fmt == 0) {
    park ();
  }

  /* First panic wins: a marker in the last row's first two pixels means a panic already drew
   * the screen; a later panic (another thread or exception) must not overwrite it. */
  volatile u32 *mark = (volatile u32 *)(g.base + (u64)(g.h - 1) * g.rb);
  if (mark[0] == 0xC0FFEE11u && mark[1] == 0x5CEEDA7Au) {
    park ();
  }
  g.x = 0;
  g.y = g.h / 8;
  g.log = 0;
  g.logn = 0;
  for (row = g.y; row < g.h; row++) {
    for (col = 0; col < g.w; col++) {
      *(volatile u32 *)(g.base + (u64)row * g.rb + (u64)col * 4) = 0;
    }
  }
  g.y += 8;
  g.log = usb_text;
  g.logn = 0;
  format (&g, fmt, args);
  /* QCOM USB state beside the panic text, formatted by the module so this renderer stays
   * inside the panic cave: phase 3=ACTIVE, 5=REFUSED; flush 3=controller taken. */
  if (QCOM_USB_REPORT) {
    u32 at = g.logn;
    unsigned long n = ((unsigned long (*)(void *, unsigned long))QCOM_USB_REPORT)(usb_text + at,
                                                                                  PANIC_TEXT_BYTES - at);
    g.logn += (u32)n;
    g.log = 0;
    text (&g, (const char *)usb_text + at);
    g.log = usb_text;
  }
  usb_len = g.logn;
  g.log = 0;
  /* Same text to USB: enqueue into the backlog, then one forced flush sends it plus the
   * pre-panic tail.  The debug.c hooks sit behind the panic_trap_to_debugger redirect,
   * so this renderer owns the flush.  A kernel without the module has both == 0. */
  if (QCOM_USB_ENQUEUE && usb_len) {
    ((unsigned long (*)(const void *, unsigned long))QCOM_USB_ENQUEUE)(usb_text, usb_len);
  }
  if (QCOM_USB_FLUSH) {
    ((void (*)(int))QCOM_USB_FLUSH)(1);
  }
  __asm__ volatile ("dsb sy");
  /* Resolved from this candidate's symbols by the patcher, never fixed addresses.
   * Values are sampled at panic time and need not form an atomic VM snapshot. */
  (void)MAX_MEM;
  hex (&g, "\npages=", *(volatile const u32 *)PAGE_TOTAL);
  hex (&g, "\nfree=", *(volatile const u32 *)PAGE_FREE);
  /* The raw argument slots are not dumped: the formatted message above already carries them (room for the PANIC_TEXT copy). */
  mark[0] = 0xC0FFEE11u;
  mark[1] = 0x5CEEDA7Au;
  __asm__ volatile ("dsb sy");
  park ();
}

/* Entry from panic(): keep the stack pointer, which addresses the variadic arguments. */
__attribute__((naked, noreturn, section(".text.a_entry"))) void panic_screen (const char *fmt)
{
  __asm__ volatile ("mov x1, sp\n\tb panic_screen_main");
}

/* The real panic_trap_to_debugger signature takes (fmt, va_list *, ...).
 * Darwin ARM64 va_list is a stack pointer; its address is passed in x1.
 * The wrapper has already established its frame, so SP is NOT the argument
 * list here. Follow exactly the one pointer supplied by the real wrapper.
 */
__attribute__((naked, noreturn, section(".text.a_common"))) void panic_screen_common (void)
{
  __asm__ volatile ("ldr x1, [x1]\n\tb panic_screen_main");
}

#include "Font.h"
__attribute__((section(".text.z_font"))) const u64 gFont[] = GLYPH_FONT;

#endif /* FB_PANIC_DUMP */
