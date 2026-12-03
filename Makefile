# Entry point for building and checking the mods. Game targets need SNMAS_GAME_DIR, the game folder that holds SNM2020/.
LUA ?= lua5.4
LUAC ?= luac
REPAK ?= repak
PYTHON ?= python3
export LUA REPAK SNMAS_GAME_DIR

LUA_FILES := $(shell find mods tests tools -name "*.lua" -not -path "*/pak/build/*")

.PHONY: all lint test verify pak dist install-dev uninstall-dev check-game

all: lint test

lint:
	$(LUAC) -p $(LUA_FILES)
	@echo "lint: $(words $(LUA_FILES)) files ok"
	tools/check-ps1.sh windows/install.ps1 windows/uninstall.ps1

test:
	tests/run.sh

check-game:
	@test -n "$(SNMAS_GAME_DIR)" || { echo "set SNMAS_GAME_DIR to the game folder that holds SNM2020/" >&2; exit 2; }
	@test -f "$(SNMAS_GAME_DIR)/SNM2020/Content/Paks/SNM2020-WindowsNoEditor.pak" || { echo "no game pak under $(SNMAS_GAME_DIR)" >&2; exit 2; }

verify: check-game
	$(PYTHON) -I tools/verify_names.py

# Built from the player's own game pak. It holds patched game files, so the zip gets it only with QUEST_PAK=1.
pak: check-game verify
	GAME_PAK="$(SNMAS_GAME_DIR)/SNM2020/Content/Paks/SNM2020-WindowsNoEditor.pak" REPAK="$(REPAK)" \
		DIST="$(CURDIR)/dist/pak" mods/SNMAS_QuestTracker/pak/build.sh
	@# The installer copies the pak only onto a game pak of this size, the version it was built from.
	stat -c %s "$(SNMAS_GAME_DIR)/SNM2020/Content/Paks/SNM2020-WindowsNoEditor.pak" > dist/pak/SNMAS_QuestLimit_P.pak.gamesize

dist: lint test verify
	build/package.sh $(if $(UE4SS_ZIP),--ue4ss "$(UE4SS_ZIP)") $(if $(QUEST_PAK),--quest-pak dist/pak/SNMAS_QuestLimit_P.pak) $(if $(MODS),--mods "$(MODS)")

install-dev: check-game
	tools/dev-install.sh install

uninstall-dev: check-game
	tools/dev-install.sh uninstall
