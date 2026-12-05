// Key state for the Lua mods. A mod asks to watch a key chord (SNMAS_KeyWatch). Once per frame this file reads the
// OS key state of the keys any mod watches and calls SNMAS_OnKey(handle, down) in that mod's Lua state when the
// chord goes down or up. Lua pays only on an edge, not on every poll.
//
// The source is GetAsyncKeyState, so the game's own input state (text entry, UI only input mode) is not seen here.
// The Lua side asks the game's PlayerInput once per press to confirm, see KeyWatch.lua. Nothing is read while another
// window has the focus, and every held chord is released then.
// Gamepad keys and mouse buttons are not supported. Their watch returns 0 and the Lua side polls them as before.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "snmas.h"

#define WATCH_MAX 128
#define MOD_NAME 64
#define FLAG_SHIFT 1
#define FLAG_CTRL 2
#define FLAG_ALT 4
#define FLAG_ANY 8

typedef struct { char mod[MOD_NAME]; int handle, vk, flags, down; } Watch;
typedef struct { const char *name; int vk; } KeyName;

static const KeyName kNames[] = {
    { "Tab", VK_TAB }, { "Enter", VK_RETURN }, { "Pause", VK_PAUSE }, { "CapsLock", VK_CAPITAL }, { "Escape", VK_ESCAPE },
    { "SpaceBar", VK_SPACE }, { "PageUp", VK_PRIOR }, { "PageDown", VK_NEXT }, { "End", VK_END }, { "Home", VK_HOME },
    { "Left", VK_LEFT }, { "Up", VK_UP }, { "Right", VK_RIGHT }, { "Down", VK_DOWN }, { "Insert", VK_INSERT },
    { "Delete", VK_DELETE }, { "BackSpace", VK_BACK }, { "Multiply", VK_MULTIPLY }, { "Add", VK_ADD },
    { "Subtract", VK_SUBTRACT }, { "Decimal", VK_DECIMAL }, { "Divide", VK_DIVIDE }, { "NumLock", VK_NUMLOCK },
    { "ScrollLock", VK_SCROLL }, { "LeftShift", VK_LSHIFT }, { "RightShift", VK_RSHIFT }, { "LeftControl", VK_LCONTROL },
    { "RightControl", VK_RCONTROL }, { "LeftAlt", VK_LMENU }, { "RightAlt", VK_RMENU }, { "Semicolon", 0xBA },
    { "Equals", 0xBB }, { "Comma", 0xBC }, { "Hyphen", 0xBD }, { "Period", 0xBE }, { "Slash", 0xBF }, { "Tilde", 0xC0 },
    { "LeftBracket", 0xDB }, { "Backslash", 0xDC }, { "RightBracket", 0xDD }, { "Apostrophe", 0xDE },
    { "Zero", '0' }, { "One", '1' }, { "Two", '2' }, { "Three", '3' }, { "Four", '4' }, { "Five", '5' }, { "Six", '6' },
    { "Seven", '7' }, { "Eight", '8' }, { "Nine", '9' },
    { "NumPadZero", VK_NUMPAD0 }, { "NumPadOne", VK_NUMPAD1 }, { "NumPadTwo", VK_NUMPAD2 }, { "NumPadThree", VK_NUMPAD3 },
    { "NumPadFour", VK_NUMPAD4 }, { "NumPadFive", VK_NUMPAD5 }, { "NumPadSix", VK_NUMPAD6 }, { "NumPadSeven", VK_NUMPAD7 },
    { "NumPadEight", VK_NUMPAD8 }, { "NumPadNine", VK_NUMPAD9 },
};

static SRWLOCK g_lock = SRWLOCK_INIT;
static Watch g_watch[WATCH_MAX];
static int g_count, g_next_handle = 1;
static unsigned char g_forced[256];

// Returns the virtual key of a Unreal key name, or 0 when unsupported. Case is ignored.
int Keys_VirtualKey(const char *name)
{
    if (!name || !*name) return 0;
    if (!name[1] && ((name[0] >= 'A' && name[0] <= 'Z') || (name[0] >= 'a' && name[0] <= 'z')))
        return name[0] & ~0x20;
    if ((name[0] == 'F' || name[0] == 'f') && name[1] >= '1' && name[1] <= '9') {
        int n = atoi(name + 1);
        char back[8];
        snprintf(back, sizeof back, "%d", n);
        if (n >= 1 && n <= 24 && !strcmp(back, name + 1)) return VK_F1 + n - 1;
    }
    for (size_t i = 0; i < sizeof kNames / sizeof kNames[0]; i++)
        if (!_stricmp(kNames[i].name, name)) return kNames[i].vk;
    return 0;
}

int Keys_Watch(const char *mod, const char *key, int flags)
{
    int vk = Keys_VirtualKey(key);
    if (!vk || !mod || !*mod) return 0;
    AcquireSRWLockExclusive(&g_lock);
    int handle = 0;
    if (g_count < WATCH_MAX) {
        Watch *w = &g_watch[g_count++];
        snprintf(w->mod, MOD_NAME, "%s", mod);
        w->handle = handle = g_next_handle++;
        w->vk = vk;
        w->flags = flags;
        w->down = 0;
    }
    ReleaseSRWLockExclusive(&g_lock);
    return handle;
}

static void RemoveAt(int i) { g_watch[i] = g_watch[--g_count]; }

void Keys_Unwatch(const char *mod, int handle)
{
    AcquireSRWLockExclusive(&g_lock);
    for (int i = 0; i < g_count; i++)
        if (g_watch[i].handle == handle && !strcmp(g_watch[i].mod, mod)) { RemoveAt(i); break; }
    ReleaseSRWLockExclusive(&g_lock);
}

// A mod's Lua state is gone (hot reload or shutdown). Its watches must not be called.
void Keys_DropMod(const char *mod)
{
    AcquireSRWLockExclusive(&g_lock);
    for (int i = g_count - 1; i >= 0; i--) if (!strcmp(g_watch[i].mod, mod)) RemoveAt(i);
    ReleaseSRWLockExclusive(&g_lock);
}

// The test driver's fake keys, a comma list of key names. They count as held whatever window has the focus.
void Keys_Force(const char *list)
{
    unsigned char next[256] = { 0 };
    char name[48];
    for (const char *p = list ? list : ""; *p;) {
        size_t n = strcspn(p, ",");
        if (n && n < sizeof name) {
            memcpy(name, p, n);
            name[n] = 0;
            next[Keys_VirtualKey(name)] = 1;
        }
        p += n + (p[n] ? 1 : 0);
    }
    next[0] = 0;
    AcquireSRWLockExclusive(&g_lock);
    memcpy(g_forced, next, sizeof g_forced);
    ReleaseSRWLockExclusive(&g_lock);
}

static int Focused(void)
{
    DWORD pid = 0;
    HWND fg = GetForegroundWindow();
    if (fg) GetWindowThreadProcessId(fg, &pid);
    return pid == GetCurrentProcessId();
}

static int KeyDown(int vk, int focused)
{
    if (g_forced[vk]) return 1;
    return focused && (GetAsyncKeyState(vk) & 0x8000) != 0;
}

// The generic modifier is held when either side is, as the Lua side counts it.
static int ModDown(int generic, int left, int right, int focused)
{
    return KeyDown(generic, focused) || KeyDown(left, focused) || KeyDown(right, focused);
}

typedef struct { char mod[MOD_NAME]; int handle, down; } Edge;

void Keys_Frame(void)
{
    if (!g_count) return;
    Edge edges[WATCH_MAX];
    int n = 0;
    int focused = Focused();
    AcquireSRWLockExclusive(&g_lock);
    int shift = ModDown(VK_SHIFT, VK_LSHIFT, VK_RSHIFT, focused);
    int ctrl = ModDown(VK_CONTROL, VK_LCONTROL, VK_RCONTROL, focused);
    int alt = ModDown(VK_MENU, VK_LMENU, VK_RMENU, focused);
    for (int i = 0; i < g_count; i++) {
        Watch *w = &g_watch[i];
        int down = KeyDown(w->vk, focused);
        if (down && !(w->flags & FLAG_ANY))
            down = shift == !!(w->flags & FLAG_SHIFT) && ctrl == !!(w->flags & FLAG_CTRL) && alt == !!(w->flags & FLAG_ALT);
        if (down == w->down) continue;
        w->down = down;
        snprintf(edges[n].mod, MOD_NAME, "%s", w->mod);
        edges[n].handle = w->handle;
        edges[n++].down = down;
    }
    ReleaseSRWLockExclusive(&g_lock);
    for (int i = 0; i < n; i++) {
        // A callback may unwatch a later edge's handle, so each is checked before its call.
        int live = 0;
        AcquireSRWLockShared(&g_lock);
        for (int j = 0; j < g_count; j++) if (g_watch[j].handle == edges[i].handle) live = 1;
        ReleaseSRWLockShared(&g_lock);
        if (!live) continue;
        char code[96];
        snprintf(code, sizeof code, "local f = SNMAS_OnKey if f then f(%d, %d) end", edges[i].handle, edges[i].down);
        if (!Bridge_Exec(edges[i].mod, code)) Keys_DropMod(edges[i].mod);
    }
}
