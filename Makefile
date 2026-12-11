.PHONY: test lint addon zip zip-ready

WOW_DIR ?= $(or $(FRT_WOW_DIR),/Applications/World of Warcraft/_forever_)
ADDONS  := $(WOW_DIR)/Interface/AddOns
# luarocks installs to ~/.luarocks/bin, which may not be on PATH.
LUACHECK ?= $(shell command -v luacheck 2>/dev/null || echo $(HOME)/.luarocks/bin/luacheck)
BUSTED   ?= $(shell command -v busted 2>/dev/null || echo $(HOME)/.luarocks/bin/busted)

test:
	@test -x "$(BUSTED)" || { echo "busted not found: luarocks install busted 2.3.0-1"; exit 1; }
	"$(BUSTED)" spec
lint:
	@test -x "$(LUACHECK)" || { echo "luacheck not found: luarocks install luacheck 1.2.0-1"; exit 1; }
	"$(LUACHECK)" addon/ spec/
# Copies each addon to the WoW AddOns folder. Then /reload in game.
ADDON_NAMES := $(notdir $(patsubst %/,%,$(wildcard addon/*/)))
addon: lint
	@test -d "$(ADDONS)" || { echo "AddOns folder not found: $(ADDONS) (set WOW_DIR=...)"; exit 1; }
	@for a in $(ADDON_NAMES); do \
		rsync -a --delete "addon/$$a/" "$(ADDONS)/$$a/" || exit 1; \
		echo "Installed $$a"; \
	done
	@echo "Installed to $(ADDONS). /reload in game."
# Zips the addon for a GitHub release, versioned from its .toc. Built from the last commit with
# git archive, and only from a clean main, so the checks and the version match what ships.
VERSION := $(shell awk -F: '/^\#\# Version:/ {gsub(/[ \t\r]/, "", $$2); print $$2; exit}' addon/ForeverRunTracker/ForeverRunTracker.toc)
zip-ready:
	@test "$$(git rev-parse --abbrev-ref HEAD)" = main || { echo "make zip runs on main"; exit 1; }
	@test -z "$$(git status --porcelain)" || { echo "Commit or stash changes first; the zip is built from the last commit"; exit 1; }
	@test -n "$(VERSION)" || { echo "No Version line in ForeverRunTracker.toc"; exit 1; }
zip: zip-ready lint test
	@mkdir -p build
	git archive --format=zip --prefix=ForeverRunTracker/ --add-file=LICENSE -o "build/ForeverRunTracker-$(VERSION).zip" HEAD:addon/ForeverRunTracker
	@echo "Built build/ForeverRunTracker-$(VERSION).zip from $$(git rev-parse --short HEAD)"
