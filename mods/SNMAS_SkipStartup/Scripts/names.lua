-- Game names SNMAS_SkipStartup depends on. The format is described in shared/SNMASCommon/names.lua.
-- Not skipped on purpose: KindredSplash and SplashScreen fade by themselves and open the next level, so they have
-- no button. Widget_AnalyticsConfirmation asks the player for consent, so a mod must not answer it.
return {
    NewsPopupClass = {
        kind = "class", name = "/Game/UI/Menu/PlayMenu/NewsPopup.NewsPopup_C", asset = "/Game/UI/Menu/PlayMenu/NewsPopup",
        how = "loaded, then NotifyOnNewObject. The popup shows the photosensitivity warning and the news",
    },
    NewsPopupContinue = {
        kind = "text", name = "Continue", asset = "/Game/UI/Menu/PlayMenu/NewsPopup",
        how = "label of the UI_Button_C inside the popup, pressed with its OnClicked dispatcher, which closes the popup",
    },
}
