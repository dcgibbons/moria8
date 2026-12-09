# VIC-20 convenience wrapper delegating to platforms/commodore/Makefile
.PHONY: build build-p3 cartridge disk run run-pal run-p3 run-p3-pal test test-memory-contract test-memory-contract-selftest test-p3-selftest clean

build:
	$(MAKE) -C .. buildvic20

build-p3:
	$(MAKE) -C .. buildvic20-p3

cartridge:
	$(MAKE) -C .. cartridgevic20

disk:
	$(MAKE) -C .. diskvic20

run:
	$(MAKE) -C .. runvic20

run-pal:
	$(MAKE) -C .. runvic20-pal

run-p3:
	$(MAKE) -C .. runvic20-p3

run-p3-pal:
	$(MAKE) -C .. runvic20-p3-pal

test:
	$(MAKE) -C ../../.. testvic20

test-memory-contract:
	$(MAKE) -C .. testvic20-memory-contract

test-memory-contract-selftest:
	$(MAKE) -C .. testvic20-memory-contract-selftest

test-p3-selftest:
	$(MAKE) -C .. testvic20-p3-selftest

clean:
	$(MAKE) -C .. clean
