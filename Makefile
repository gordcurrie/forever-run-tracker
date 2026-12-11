.PHONY: test lint addon zip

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
# Zips the addon for a GitHub release, versioned from its .toc.
VERSION := $(shell sed -n 's/^\#\# Version: *//p' addon/ForeverRunTracker/ForeverRunTracker.toc | tr -d '\r')
zip: lint test
	@mkdir -p build
	@rm -f build/ForeverRunTracker-$(VERSION).zip
	cd addon && zip -qr ../build/ForeverRunTracker-$(VERSION).zip ForeverRunTracker -x '*.DS_Store'
	@echo "Built build/ForeverRunTracker-$(VERSION).zip"
