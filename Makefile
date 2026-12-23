CC ?= gcc
CROSS_CC ?= aarch64-linux-musl-gcc
CROSS_OBJDUMP ?= aarch64-linux-musl-objdump
CFLAGS_COMMON = -O2 -Wall -Wextra -Wstack-usage=8192

.PHONY: all build-x86 build-aarch64 test test-daemon test-shift-play test-maintenance test-obd-ctl test-tools demo audit clean

all: build-x86

build-x86: obd-daemon/bmw_obd_daemon_x86

obd-daemon/bmw_obd_daemon_x86: obd-daemon/bmw_obd_daemon.c
	$(CC) $(CFLAGS_COMMON) -pthread $< -lm -o $@

build-aarch64:
	@command -v "$(CROSS_CC)" >/dev/null 2>&1 || { \
		echo "ERROR: Cross-compiler '$(CROSS_CC)' not found. Set CROSS_CC=/path/to/aarch64-linux-musl-gcc"; \
		exit 1; \
	}
	$(CROSS_CC) $(CFLAGS_COMMON) -static -pthread obd-daemon/bmw_obd_daemon.c -lm -o obd-daemon/bmw_obd_daemon_aarch64
	CROSS_CC="$(CROSS_CC)" CROSS_OBJDUMP="$(CROSS_OBJDUMP)" bash obd-daemon/build_shift_play.sh

test-daemon: build-x86
	@set -e; probe=$$(mktemp); trap 'rm -f "$${probe:?}"' EXIT; \
	$(CC) $(CFLAGS_COMMON) -pthread obd-daemon/test_schedule.c -lm -o "$$probe"; "$$probe"
	python3 obd-daemon/test_daemon.py

test-shift-play:
	bash obd-daemon/build_shift_play.sh

test-obd-ctl:
	sh cluster-ui/tests/test_obd_ctl_persist.sh

test-maintenance:
	node cluster-ui/tests/test_maintenance.js
	node cluster-ui/tests/test_wheel_input.js

test-tools:
	@set -eu; \
	TMP_DIR=$$(mktemp -d /tmp/jly_tools_test.XXXXXX); \
	trap 'rm -rf "$${TMP_DIR:?}"' EXIT; \
	printf 'import QtQuick 2.12\nItem {\n    property string mDATE: "x"\n}\n' > "$$TMP_DIR/SerialNumber.qml.orig"; \
	cp "$$TMP_DIR/SerialNumber.qml.orig" "$$TMP_DIR/SerialNumber.qml"; \
	printf '#!/bin/sh\nREGION=0\n' > "$$TMP_DIR/model"; \
	bash tools/patch_serial_number.sh apply "$$TMP_DIR/SerialNumber.qml"; \
	grep -q 'mLoggingBootstrapLoaderId' "$$TMP_DIR/SerialNumber.qml"; \
	bash tools/patch_serial_number.sh apply "$$TMP_DIR/SerialNumber.qml"; \
	test "$$(grep -c 'mLoggingBootstrapLoaderId' "$$TMP_DIR/SerialNumber.qml")" -eq 1; \
	bash tools/patch_serial_number.sh rollback "$$TMP_DIR/SerialNumber.qml"; \
	cmp -s "$$TMP_DIR/SerialNumber.qml" "$$TMP_DIR/SerialNumber.qml.orig"; \
	bash tools/patch_serial_number.sh apply "$$TMP_DIR/SerialNumber.qml"; \
	rm -f "$$TMP_DIR/SerialNumber.qml.bak-stock"; \
	bash tools/patch_serial_number.sh rollback "$$TMP_DIR/SerialNumber.qml"; \
	cmp -s "$$TMP_DIR/SerialNumber.qml" "$$TMP_DIR/SerialNumber.qml.orig"; \
	printf 'import QtQuick 2.12\nItem {\n    Loader {\n        id: mLoggingBootstrapLoaderId\n        onStatusChanged: { if (status === Loader.Error) { console.log("e"); } }\n    }\n}\n' > "$$TMP_DIR/SerialLegacy.qml"; \
	printf 'import QtQuick 2.12\nItem {\n}\n' > "$$TMP_DIR/SerialLegacy.expected"; \
	bash tools/patch_serial_number.sh rollback "$$TMP_DIR/SerialLegacy.qml"; \
	cmp -s "$$TMP_DIR/SerialLegacy.qml" "$$TMP_DIR/SerialLegacy.expected"; \
	python3 -c 'import pathlib, struct, sys; hdr = bytearray(64); hdr[0:5] = b"\x7fELF\x02"; struct.pack_into("<H", hdr, 18, 183); pathlib.Path(sys.argv[1]).write_bytes(hdr)' "$$TMP_DIR/dummy_daemon"; \
	cp "$$TMP_DIR/dummy_daemon" "$$TMP_DIR/dummy_play"; \
	chmod +x "$$TMP_DIR/dummy_daemon" "$$TMP_DIR/dummy_play"; \
	JLY_ZIP_PASSWORD=TEST_PASS_123 python3 tools/build_package.py \
		--stock-serial-qml "$$TMP_DIR/SerialNumber.qml" \
		--stock-model "$$TMP_DIR/model" \
		--daemon-bin "$$TMP_DIR/dummy_daemon" \
		--shift-play-bin "$$TMP_DIR/dummy_play" \
		--out-dir "$$TMP_DIR/dist"; \
	test -f "$$TMP_DIR/dist/JLY_Dash.zip" && test -f "$$TMP_DIR/dist/JLY_Dash-rollback.zip"; \
	JLY_ZIP_PASSWORD=TEST_PASS_123 python3 tools/build_package.py --wheel \
		--stock-serial-qml "$$TMP_DIR/SerialNumber.qml" \
		--stock-model "$$TMP_DIR/model" \
		--daemon-bin "$$TMP_DIR/dummy_daemon" \
		--shift-play-bin "$$TMP_DIR/dummy_play" \
		--out-dir "$$TMP_DIR/dist-wheel"; \
	python3 -c 'import sys, zipfile; has = [[n[21:] for n in zipfile.ZipFile(p).namelist() if n.startswith("JLY_Dash/etc/logging/wheel")] for p in sys.argv[1:]]; assert has == [[], ["wheel.on"]], has' "$$TMP_DIR/dist/JLY_Dash.zip" "$$TMP_DIR/dist-wheel/JLY_Dash.zip"; \
	echo "TOOLS TESTS PASSED!"

demo:
	python3 tools/build_demo_html.py

audit:
	python3 tools/audit_public_release.py

test: test-daemon test-shift-play test-maintenance test-obd-ctl test-tools audit
	python3 tools/trips_test.py
	python3 tools/events_test.py

clean:
	rm -f obd-daemon/bmw_obd_daemon_x86 obd-daemon/bmw_obd_daemon_aarch64 obd-daemon/shift_play_aarch64 obd-daemon/shift_play_x86
	rm -rf dist build __pycache__ tools/__pycache__
