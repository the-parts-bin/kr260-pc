# pc-run: the board-side machine runner (Linux, AArch64; built by Buildroot).
#   make          pc-run
#   make test     host unit tests

CXX      ?= g++
CXXFLAGS ?= -O2 -g
CXXFLAGS += -std=c++17 -Wall -Wextra

.PHONY: all test install clean

all: pc-run

pc-run: main.cpp shell.cpp disk.cpp input.cpp control.cpp picture.cpp cmos.cpp shell.h disk.h \
		input.h control.h picture.h cmos.h
	$(CXX) $(CXXFLAGS) $(LDFLAGS) -o $@ main.cpp shell.cpp disk.cpp input.cpp control.cpp \
		picture.cpp cmos.cpp

install: pc-run
	install -D -m 0755 pc-run $(DESTDIR)/usr/bin/pc-run

test: test_input test_disk test_control test_picture test_cmos
	./test_input
	./test_disk
	./test_control
	./test_picture
	./test_cmos

test_cmos: test_cmos.cpp cmos.cpp cmos.h shell.h
	$(CXX) $(CXXFLAGS) -o $@ test_cmos.cpp cmos.cpp

test_input: test_input.cpp input.cpp input.h
	$(CXX) $(CXXFLAGS) -o $@ test_input.cpp input.cpp

test_disk: test_disk.cpp disk.cpp disk.h shell.h
	$(CXX) $(CXXFLAGS) -o $@ test_disk.cpp disk.cpp

test_control: test_control.cpp control.cpp control.h
	$(CXX) $(CXXFLAGS) -o $@ test_control.cpp control.cpp

test_picture: test_picture.cpp picture.cpp picture.h
	$(CXX) $(CXXFLAGS) -o $@ test_picture.cpp picture.cpp

clean:
	rm -f pc-run test_input test_disk test_control test_picture
