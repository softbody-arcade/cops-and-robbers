LUA := $(shell command -v lua5.3 2>/dev/null || command -v lua)
SERVER := .testserver
ARCHIVE_EPOCH := 315532800

.PHONY: test vuecheck package install-server clean deploy version hooks privacy doctor

test:
	$(LUA) tests/run.lua tests/test_*.lua
	$(LUA) tests/playtest_suites_test.lua
	python3 -I tests/privacy_check_test.py
	bash tests/board_test.sh
	bash tests/condition_names_test.sh
	bash tests/release_test.sh
	bash tests/doctor_test.sh
	bash tests/install_server_test.sh
	bash tests/server_test.sh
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
	cd tools/vuecheck && node --experimental-vm-modules panel-tabs.test.mjs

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

.PHONY: start start-test stop server-log
ifneq ($(origin SHA),undefined)
start start-test: export SHA := $(value SHA)
endif
start start-test: export PLAYTEST := $(value PLAYTEST)
start start-test: export ARCADE_BASE := $(value ARCADE_BASE)
start start-test: export BEAMNG_USER := $(value BEAMNG_USER)
start start-test stop:
	./scripts/server $@

server-log:
	./scripts/server log
