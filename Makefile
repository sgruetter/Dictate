SHELL := /bin/bash
SWIFT_FORMAT := xcrun swift-format
FORMAT_TARGETS := Sources Tests Package.swift

.PHONY: build release test format format-check lint changelog-check check bundle install dmg release-github clean

build:
	swift build

release:
	swift build -c release

test:
	swift test

format:
	$(SWIFT_FORMAT) format --configuration .swift-format --in-place --recursive $(FORMAT_TARGETS)

format-check:
	@failed=0; \
	while IFS= read -r -d '' f; do \
		if ! diff -q "$$f" <($(SWIFT_FORMAT) format --configuration .swift-format "$$f") >/dev/null; then \
			echo "Needs formatting: $$f"; \
			failed=1; \
		fi; \
	done < <(find Sources Tests -name '*.swift' -type f -print0; printf 'Package.swift\0'); \
	exit $$failed

lint:
	$(SWIFT_FORMAT) lint --configuration .swift-format --strict --recursive $(FORMAT_TARGETS)

changelog-check:
	./scripts/check-changelog.sh

check: format-check lint changelog-check test build

bundle:
	./scripts/bundle-app.sh

install:
	./scripts/install-app.sh

dmg:
	./scripts/package-dmg.sh

release-github:
	./scripts/release-github.sh

clean:
	swift package clean
	rm -rf dist
