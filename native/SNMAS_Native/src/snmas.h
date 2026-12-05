#pragma once
#include <windows.h>
#include <stdint.h>

void Log(const wchar_t *fmt, ...);
// Returns 0 when the engine is not ready yet and the call should be retried, 1 when done or given up.
int Prof_Install(HMODULE ue4ss, HMODULE self);
void Prof_Shutdown(void);
// Called once per frame on the game thread after Prof_Install returned 1.
void Prof_Frame(void);
// Starts the update check thread when native.cfg has update_check = 1.
void Update_Start(HMODULE self);

// Profiling switch and stats text, shared with Lua through bridge.c. Prof_CopyStats returns the length copied and 0
// while profiling is off. Prof_SetProfiling returns 1 when the overlay mode of native.cfg is on, so it can take effect.
int Prof_SetProfiling(int on);
int Prof_Active(void);
size_t Prof_CopyStats(char *out, size_t cap);

#define LOOP_KEY 128
typedef struct { char key[LOOP_KEY]; double ms_s, calls_s; } LoopRow;
void Loop_Reset(void);
void Loop_Report(const char *key, double us, double calls);
// Once per second: the callbacks that cost the most over the last few seconds.
int Loop_Top(LoopRow *rows, int max);
// Logs the top max callbacks since the previous call.
void Loop_LogTop(int max);

// Registers the SNMAS_* Lua functions and the callback timer in every Lua mod. Returns 0 when UE4SS lacks an export.
int Bridge_Install(HMODULE ue4ss, void *mod_object);

// Key watching, see keys.c. Keys_Watch returns a handle, or 0 when the key is unsupported or the table is full.
// flags: 1 shift, 2 ctrl, 4 alt must be held and no other modifier, 8 ignores the modifiers.
int Keys_VirtualKey(const char *name);
int Keys_Watch(const char *mod, const char *key, int flags);
void Keys_Unwatch(const char *mod, int handle);
void Keys_DropMod(const char *mod);
void Keys_Force(const char *list);
// Called once per frame on the game thread.
void Keys_Frame(void);

// Runs Lua code in the state of the named mod. Returns 0 when the mod has no state or the call raised.
int Bridge_Exec(const char *mod, const char *code);
