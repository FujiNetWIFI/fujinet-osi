# FujiNet BASIC for OS-65D V3.3: build/fujnet.bin (the resident) and
# build/os65d33-fujinet.65d (OS-65D V3.3 for the C1P with it on board).
# tools/fetch.sh first: the base disk isn't in the repo.

CA65 ?= ca65
LD65 ?= ld65
PYTHON ?= python3 -I
BASE ?= refs/c1-os65d.65d

SRC := $(wildcard src/*.s src/*.inc)

all: build/os65d33-fujinet.65d

build/fujnet.o: $(SRC)
	@mkdir -p build
	$(CA65) -g -I src -l build/fujnet.lst -o $@ src/fujnet.s

build/fujnet.bin: build/fujnet.o src/fujnet.cfg
	$(LD65) -C src/fujnet.cfg -m build/fujnet.map -Ln build/fujnet.lbl -o $@ build/fujnet.o
	@$(PYTHON) -c 'import os,sys; n=os.path.getsize(sys.argv[1]); print("fujnet.bin: %d bytes, %d tracks" % (n, -(-n//2048)))' $@

build/os65d33-fujinet.65d: build/fujnet.bin tools/os65d.py $(BASE)
	$(PYTHON) tools/os65d.py build $(BASE) build/fujnet.bin $@

test:
	$(PYTHON) -m unittest discover -s tests -p 'test_*.py'

clean:
	rm -rf build

.PHONY: all test clean
