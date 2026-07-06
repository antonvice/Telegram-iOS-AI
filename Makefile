.PHONY: setup deps doctor project build-all build-ios sim device release-sim release install launch run clean clean-cache

setup:
	./scripts/ios-build setup

deps:
	./scripts/ios-build deps

doctor:
	./scripts/ios-build doctor

project:
	./scripts/ios-build project

build-all: sim

build-ios: sim

sim:
	./scripts/ios-build sim

device:
	./scripts/ios-build device

release-sim:
	./scripts/ios-build release-sim

release:
	./scripts/ios-build release

install:
	./scripts/ios-build install

launch:
	./scripts/ios-build launch

run:
	./scripts/ios-build run

clean:
	./scripts/ios-build clean

clean-cache:
	./scripts/ios-build clean-cache
