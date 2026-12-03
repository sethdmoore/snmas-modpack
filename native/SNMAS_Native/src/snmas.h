#pragma once
#include <windows.h>
#include <stdint.h>

void Log(const wchar_t *fmt, ...);
// Returns 0 when the engine is not ready yet and the call should be retried, 1 when done or given up.
int Prof_Install(HMODULE ue4ss, HMODULE self);
void Prof_Shutdown(void);
// Starts the update check thread when native.cfg has update_check = 1.
void Update_Start(HMODULE self);
