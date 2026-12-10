SWIFTPM_SCRATCH ?= $(HOME)/Library/Caches/tokie/swiftpm
DERIVED_DATA ?=
CONFIG ?= Debug
XCODEBUILD_FLAGS ?=

DERIVED_DATA_ARGS := $(if $(strip $(DERIVED_DATA)),-derivedDataPath "$(DERIVED_DATA)",)

.PHONY: project test test-swift test-scripts build build-release clean clean-caches

project:
	xcodegen generate

test-swift:
	swift test --package-path Packages --scratch-path "$(SWIFTPM_SCRATCH)"

test-scripts:
	python3 -m unittest discover -s scripts -p 'test_*.py' -v

test: test-swift test-scripts

build: project
	xcodebuild -project Tokie.xcodeproj -scheme Tokie -configuration $(CONFIG) $(DERIVED_DATA_ARGS) $(XCODEBUILD_FLAGS) build

build-release: project
	xcodebuild -project Tokie.xcodeproj -scheme Tokie -configuration Release $(DERIVED_DATA_ARGS) $(XCODEBUILD_FLAGS) CODE_SIGNING_ALLOWED=NO build

clean:
	rm -rf build dist Packages/.build Packages/*/.build Packages/.swiftpm Packages/*/.swiftpm Tokie.xcodeproj/-Xcc

clean-caches: clean
	rm -rf "$(SWIFTPM_SCRATCH)" /tmp/tokie-swiftpm /tmp/tokie-derived-data
