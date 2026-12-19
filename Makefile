FARIC ?= ../fari/bin/faric

.PHONY: fari-sync fari-check test build

fari-sync:
	go -C tools/farisync run . -faric "$(FARIC)"

fari-check:
	go -C tools/farisync run . -faric "$(FARIC)" -check

test:
	@TMPDIR_TEST="$$(mktemp -d "$${TMPDIR:-/tmp}/vitrum-fari-test.XXXXXX")"; \
	trap 'rm -rf "$$TMPDIR_TEST"' EXIT; \
	swiftc -swift-version 6 -parse-as-library -framework AppKit -framework WebKit \
		FariAppStateGen.swift FariMenusGen.swift FariThemeGen.swift VitrumCore.swift Tests/FariVitrumTests.swift \
		-o "$$TMPDIR_TEST/vitrum_fari_tests" && \
	"$$TMPDIR_TEST/vitrum_fari_tests"

build:
	./build.sh
