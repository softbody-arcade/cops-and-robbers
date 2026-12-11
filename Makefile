ifneq ($(origin SHA),undefined)
override export SHA := $(value SHA)
endif
ifneq ($(origin PLAYTEST),undefined)
override export PLAYTEST := $(value PLAYTEST)
endif
ifneq ($(origin ARCADE_BASE),undefined)
override export ARCADE_BASE := $(value ARCADE_BASE)
endif
ifneq ($(origin BEAMNG_USER),undefined)
override export BEAMNG_USER := $(value BEAMNG_USER)
endif
ifneq ($(origin PLAYTEST_KEEP),undefined)
override export PLAYTEST_KEEP := $(value PLAYTEST_KEEP)
endif

LUA := $(shell command -v lua5.3 2>/dev/null || command -v lua)
SERVER := .testserver
ARCHIVE_EPOCH := 315532800

.PHONY: test vuecheck package install-server clean deploy version hooks privacy doctor

test:
	$(LUA) tests/run.lua tests/test_*.lua
	for file in tests/test_*.lua; do set -- "$$file" "$$@"; done; \
		$(LUA) tests/run.lua "$$@"
	$(LUA) tests/playtest_suites_test.lua
	python3 -I tests/privacy_check_test.py
	bash tests/board_test.sh
	bash tests/condition_names_test.sh
	bash tests/release_test.sh
	bash tests/doctor_test.sh
	bash tests/install_server_test.sh
	bash tests/server_test.sh
	bash tests/playtest_targets_test.sh
	bash tests/base_pin_test.sh

doctor:
	scripts/doctor

privacy:
	scripts/privacy-check tree HEAD

hooks:
	git config core.hooksPath .githooks

vuecheck:
	cd tools/vuecheck && $(if $(CI),npm ci,npm install) --silent --no-audit --no-fund && node check.mjs ../../client/ui
	cd tools/vuecheck && node --experimental-vm-modules hud-settings.test.mjs
	cd tools/vuecheck && node --experimental-vm-modules hud-presentation.test.mjs
	cd tools/vuecheck && node --experimental-vm-modules panel-tabs.test.mjs
	cd tools/vuecheck && node --experimental-vm-modules settings-data.test.mjs
	cd tools/vuecheck && node --experimental-vm-modules display-repairs.test.mjs
	cd tools/vuecheck && node --experimental-vm-modules announcements-presentation.test.mjs
	cd tools/vuecheck && node --experimental-vm-modules help-presentation.test.mjs
	cd tools/vuecheck && node --experimental-vm-modules board-presentation.test.mjs
	cd tools/vuecheck && node --experimental-vm-modules presentation-boundary.test.mjs
	node --test tools/vuecheck/icons.test.mjs

package: clean
	mkdir -p dist/Client dist/Server dist/release dist/stage
	rsync -rpL --chmod=D755,F644 client/scripts client/lua client/mod_info client/ui client/art dist/stage/
	find dist/stage -exec touch -h -d @$(ARCHIVE_EPOCH) {} +
	cd dist/stage && find scripts lua mod_info ui art -print > ../client-files
	LC_ALL=C sort -o dist/client-files dist/client-files
	cd dist/stage && TZ=UTC zip -qX ../Client/CopsAndRobbers.zip -@ < ../client-files
	rm -rf dist/stage dist/client-files
	rsync -a --exclude data server/CopsAndRobbers dist/Server/
	cp dist/Client/CopsAndRobbers.zip dist/release/
	tar --sort=name --mtime=@$(ARCHIVE_EPOCH) --owner=0 --group=0 --numeric-owner --mode=a-st,u+rw,go-w,a+rX -cf dist/server.tar -C dist/Server CopsAndRobbers
	gzip -n -c dist/server.tar > dist/release/CopsAndRobbers-server.tar.gz
	rm dist/server.tar
	cd dist/release && sha256sum CopsAndRobbers.zip CopsAndRobbers-server.tar.gz > SHA256SUMS

install-server: package
	@installed="$(SERVER)/Resources/Server/CopsAndRobbers"; \
	if [ -e "$$installed/config.json.saving-backup" ] && [ ! -e "$$installed/config.json" ]; then \
		echo "install-server: config.json is missing but config.json.saving-backup holds the last good copy. In $$installed, rename config.json.saving-backup to config.json; then run the start command again." >&2; \
		exit 1; \
	fi
	mkdir -p "$(SERVER)/Resources/Client" "$(SERVER)/Resources/Server/CopsAndRobbers"
	cp dist/Client/CopsAndRobbers.zip "$(SERVER)/Resources/Client/"
	rsync -a --delete --filter='P /config.json*' --filter='P /data' dist/Server/CopsAndRobbers/ "$(SERVER)/Resources/Server/CopsAndRobbers/"

clean:
	rm -rf dist

deploy: package
	./scripts/deploy.sh

version: export RELEASE_VERSION := $(value V)
version: export RELEASE_FROM := $(value FROM)
version: export VERSION_LUA := $(LUA)
version:
	./scripts/version.sh "$$RELEASE_VERSION"

.PHONY: start start-test stop server-log game game-stop playtest playtest-sign-in clients-stop
start start-test stop:
	./scripts/server $@

server-log:
	./scripts/server log

NEED_BASE = [ -n "$$ARCADE_BASE" ] || { echo '$@ requires ARCADE_BASE pointing to a trusted arcade-base checkout.' >&2; exit 1; }
define SERVER_PORT
port=$$(awk '\
  function unsupported_quotes(line, i, character, quote) { \
    for (i = 1; i <= length(line); i++) { \
      character = substr(line, i, 1); \
      if (quote != "") { \
        if (quote == "\"" && character == "\\") i++; \
        else if (character == quote) quote = ""; \
      } else if (character == "#") { \
        break; \
      } else if (character == "\"" || character == "\047") { \
        if (substr(line, i, 3) == character character character) return 1; \
        quote = character; \
      } \
    } \
    return quote != ""; \
  } \
  /^[[:space:]]*(#|$$)/ { next } \
  unsupported_quotes($$0) { unsupported = 1; next } \
  /^[[:space:]]*\[/ { \
    if ($$0 !~ /^[[:space:]]*\[[[:space:]]*[[:alnum:]_.-]+[[:space:]]*\][[:space:]]*(#.*)?$$/) { unsupported = 1; next } \
    section = $$0; sub(/^[[:space:]]*\[[[:space:]]*/, "", section); sub(/[[:space:]]*\].*$$/, "", section); \
    if (section ~ /^General(\.|$$)/) has_general = 1; \
    next; \
  } \
  section == "" && /^[[:space:]]*(General|"General"|\047General\047)[[:space:]]*[.=]/ { unsupported = 1; next } \
  (section == "" || section == "General") && /^[[:space:]]*(Port|"Port"|\047Port\047)[[:space:]]*[.=]/ { \
    count[section]++; \
    if ($$0 ~ /^[[:space:]]*Port[[:space:]]*=[[:space:]]*[1-9][0-9]*[[:space:]]*(#.*)?$$/) { \
      value = $$0; sub(/^[^=]*=[[:space:]]*/, "", value); sub(/[[:space:]#].*$$/, "", value); \
      if (value + 0 <= 65535) ports[section] = value; \
    } \
  } \
  END { \
    section = has_general ? "General" : ""; \
    if (unsupported || count[section] != 1 || !(section in ports)) exit 1; \
    print ports[section]; \
  }' .testserver/ServerConfig.toml 2>/dev/null) || { \
  echo '$@ requires a plain decimal Port (1–65535) in [General], or at the top level if [General] is absent, in .testserver/ServerConfig.toml. Use simple table headers and single-line strings.' >&2; exit 1; \
}
endef

define PLAYTEST_BASE
refuse() { printf '%s: %s\n' '$@' "$$*" >&2; exit 1; }; \
checkout=$$(pwd -P); \
if [[ ! -v ARCADE_BASE ]]; then \
  allowed_url() { \
    case "$$1" in \
      https://github.com/softbody-arcade/arcade-base|git@github.com:softbody-arcade/arcade-base.git) return 0 ;; \
      *) return 1 ;; \
    esac; \
  }; \
  manifest=$$(git config --file .gitmodules --get-regexp '^submodule\..*\.path$$') && \
    [[ $$manifest == 'submodule.base.path base' ]] || refuse 'expected base as the only submodule'; \
  url=$$(git config --file .gitmodules --get-all submodule.base.url) && allowed_url "$$url" || \
    refuse 'unexpected base submodule URL in .gitmodules'; \
  cmp -s .gitmodules <(git show HEAD:.gitmodules) || refuse 'the base submodule declaration must match HEAD'; \
  url=$$(git config --local --get-all submodule.base.url) && allowed_url "$$url" || \
    refuse 'unexpected configured base submodule URL'; \
  [[ ! -L base ]] && [[ $$(git -C base rev-parse --show-toplevel 2>/dev/null) == "$$checkout/base" ]] || \
    refuse 'initialize the base submodule with git submodule update --init -- base'; \
  url=$$(git -C base config --local --get-all remote.origin.url) && allowed_url "$$url" || \
    refuse 'unexpected base checkout URL'; \
  pin=$$(git rev-parse --verify HEAD:base) && status=$$(git submodule status -- base) && \
    [[ $$status == " $$pin base" || $$status == " $$pin base ("* ]] && \
    [[ $$(git -C base rev-parse --verify HEAD) == "$$pin" ]] || refuse 'base must match the pinned commit in HEAD'; \
  changes=$$(git -C base status --porcelain --untracked-files=all --ignore-submodules=none) && [[ -z $$changes ]] || \
    refuse 'base submodule must be clean'; \
  for entry in probes/playtest/run probes/playtest/provision-server; do \
    tree_entry=$$(git -C base ls-tree "$$pin" -- "$$entry") || refuse "cannot inspect pinned $$entry"; \
    read -r mode type object path <<< "$$tree_entry"; \
    [[ $$mode == 100755 && $$type == blob && $$path == "$$entry" && ! -L base/$$entry && -f base/$$entry && -x base/$$entry ]] && \
      [[ $$(git -C base hash-object --no-filters -- "$$entry") == "$$object" ]] || \
      refuse "base needs the pinned executable $$entry. Update the pin or select a trusted ARCADE_BASE"; \
  done; \
  export ARCADE_BASE="$$checkout/base"; \
else \
  [[ -n $$ARCADE_BASE ]] && ARCADE_BASE=$$(cd -- "$$ARCADE_BASE" >/dev/null && pwd -P) || \
    refuse 'ARCADE_BASE must point to a trusted arcade-base checkout'; \
fi; \
runner="$$ARCADE_BASE/probes/playtest/run"; \
[[ -x $$runner ]] || refuse 'the selected Arcade Base needs an executable probes/playtest/run'
endef

playtest playtest-sign-in: SHELL := /bin/bash
playtest: override export SUITE := $(value SUITE)

game:
	@$(NEED_BASE); \
	$(SERVER_PORT); \
	"$$ARCADE_BASE/probes/playtest/run" game --checkout "$$(pwd)" --server-port "$$port" --server-unit cnr-testserver --server-log .testserver/server-run.out

game-stop:
	@$(NEED_BASE); \
	"$$ARCADE_BASE/probes/playtest/run" stop

clients-stop:
	@$(NEED_BASE); \
	"$$ARCADE_BASE/probes/playtest/clients" stop-all

playtest:
	@[ -n "$$SUITE" ] || { echo 'playtest requires SUITE=<suite name>.' >&2; exit 1; }; \
	if [ "$${SHA+x}" = x ] && [ -z "$$SHA" ]; then echo 'SHA is empty' >&2; exit 1; fi; \
	$(PLAYTEST_BASE); \
	provisioner="$$ARCADE_BASE/probes/playtest/provision-server"; \
	[[ -x $$provisioner ]] || refuse 'the selected Arcade Base needs probes/playtest/provision-server'; \
	server=$$("$$provisioner" .testserver) || exit 1; \
	if [[ $$server =~ ^port=([1-9][0-9]{0,4})$$'\n'managed=(yes|no)$$ ]]; then \
	  port=$${BASH_REMATCH[1]}; managed=$${BASH_REMATCH[2]}; \
	else refuse 'unexpected server provisioner output'; fi; \
	[[ $$port -le 65535 ]] || refuse 'invalid provisioned server port'; \
	stamp=$$(date +%Y%m%d-%H%M%S); \
	salt=$$(od -An -N2 -tx1 /dev/urandom | tr -d ' \n'); \
	run_dir=".playtest/$$SUITE-$$stamp-$$salt"; \
	set -- --suite "$$SUITE" --checkout "$$checkout" --keep "$$run_dir/suites" --report "$$run_dir" --server-port "$$port"; \
	if [[ $$managed == yes ]]; then set -- "$$@" --managed-server; else set -- "$$@" --server-unit cnr-testserver; fi; \
	set -- "$$@" --server-log .testserver/server-run.out --stage ./scripts/server --stage-arg start-test; \
	if [[ -v SHA ]]; then set -- "$$@" --sha "$$SHA"; fi; \
	exec "$$runner" suite "$$@"

playtest-sign-in:
	@$(PLAYTEST_BASE); \
	exec "$$runner" sign-in --checkout "$$checkout"
