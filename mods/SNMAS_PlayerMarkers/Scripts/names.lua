-- Game names SNMAS_PlayerMarkers depends on. The format is described in shared/SNMASCommon/names.lua.
-- The zone map builds a MapMarker_C for each player: AddMapMarker(Type, PlayerState, texture). Type 0 is the own
-- marker (OwnPlayerMarker), type 1 the others (OtherPlayerMarkers, rebuilt from GameState.PlayerArray on every open).
return {
    ZoneMapClass = {
        kind = "class", name = "/Game/Moz/Map/MapOverhaul/WBP_ZoneMap.WBP_ZoneMap_C", asset = "/Game/Moz/Map/MapOverhaul/WBP_ZoneMap",
        how = "loaded, then its player marker functions are hooked",
    },
    AddOtherPlayerMarkers = {
        kind = "function", name = "AddOtherPlayerMarkers", asset = "/Game/Moz/Map/MapOverhaul/WBP_ZoneMap",
        how = "RegisterHook, markers are styled after it runs",
    },
    RebaseOwnPlayerMarker = {
        kind = "function", name = "RebaseOwnPlayerMarker", asset = "/Game/Moz/Map/MapOverhaul/WBP_ZoneMap",
        how = "RegisterHook, the own marker is styled after it runs",
    },
    OwnMarker = {
        kind = "property", name = "OwnPlayerMarker", asset = "/Game/Moz/Map/MapOverhaul/WBP_ZoneMap",
        how = "read on the zone map, the local player's MapMarker",
    },
    OtherMarkers = {
        kind = "property", name = "OtherPlayerMarkers", asset = "/Game/Moz/Map/MapOverhaul/WBP_ZoneMap",
        how = "array read on the zone map, one MapMarker per other player",
    },
    MapManagerClassPath = {
        kind = "class", name = "/Game/Moz/Map/MapOverhaul/WBP_MapManager.WBP_MapManager_C", asset = "/Game/Moz/Map/MapOverhaul/WBP_MapManager",
        how = "loaded, then its Toggle and Close handler are hooked to stop the pulse when the map closes",
    },
    MapToggle = { kind = "function", name = "Toggle", asset = "/Game/Moz/Map/MapOverhaul/WBP_MapManager", how = "RegisterHook, runs when the map opens or closes" },
    MapClose = {
        kind = "function", name = "BndEvt__WBP_MapManager_Close_K2Node_ComponentBoundEvent_0_OnButtonClickedEvent__DelegateSignature",
        asset = "/Game/Moz/Map/MapOverhaul/WBP_MapManager", how = "RegisterHook, the close button",
    },
    MapManagerClass = {
        kind = "class", name = "WBP_MapManager_C", asset = "/Game/Moz/Map/MapOverhaul/WBP_MapManager",
        how = "an ancestor of the zone map, its visibility tells whether the map is open",
    },
    MarkerActor = {
        kind = "property", name = "Actor", asset = "/Game/Moz/Map/MapMarker",
        how = "read on a marker, the player's PlayerState",
    },
    MarkerIcon = { kind = "widget", name = "Icon", asset = "/Game/Moz/Map/MapMarker", how = "Image tinted with SetColorAndOpacity" },
    MarkerShadow = { kind = "widget", name = "Shadow", asset = "/Game/Moz/Map/MapMarker", how = "Image behind the icon, enlarged and whitened on the own marker" },
    MarkerName = { kind = "widget", name = "PlayerName", asset = "/Game/Moz/Map/MapMarker", how = "TextBlock with the player's name, tinted with SetColorAndOpacity" },
    PlayerId = { kind = "engine", name = "PlayerId", how = "APlayerState property, replicated, read to rank the players" },
    PlayerName = { kind = "engine", name = "GetPlayerName", how = "APlayerState function, the rank key when PlayerId cannot be read" },
    SetColorAndOpacity = { kind = "engine", name = "SetColorAndOpacity", how = "Image takes a LinearColor, TextBlock a SlateColor" },
    SetRenderScale = { kind = "engine", name = "SetRenderScale", how = "Widget function, enlarges the own marker and its shadow" },
}
