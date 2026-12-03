-- Game names SNMAS_TestDriver depends on. The format is described in shared/SNMASCommon/names.lua.
return {
    ExecuteConsoleCommand = { kind = "engine", name = "ExecuteConsoleCommand", how = "KismetSystemLibrary function, called by name" },
    SetMouseLocation = { kind = "engine", name = "SetMouseLocation", how = "PlayerController function, viewport pixels" },
    GetViewportSize = { kind = "engine", name = "GetViewportSize", how = "PlayerController function, for mousecenter" },
}
