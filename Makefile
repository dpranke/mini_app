# Makefile for MiniApp — minimal Mac desktop application

CC       = clang
CFLAGS   = -fobjc-arc -Wall -Wextra \
           -Wno-unused-parameter \
           -mmacosx-version-min=10.14 \
           -framework Cocoa
CC_C     = clang
CFLAGS_C = -Wall -Wextra -std=c11 -mmacosx-version-min=10.14

TARGET   = MiniApp
LAUNCHER = launcher
SRC      = mini_app.m
SRC_L    = launcher.c

.PHONY: all debug clean run bench

all: $(TARGET) $(LAUNCHER)

$(TARGET): $(SRC)
	$(CC) $(CFLAGS) -O2 -o $@ $<

$(LAUNCHER): $(SRC_L)
	$(CC_C) $(CFLAGS_C) -O2 -o $@ $<

debug: $(SRC) $(SRC_L)
	$(CC) $(CFLAGS) -g -O0 -o $(TARGET) $(SRC)
	$(CC_C) $(CFLAGS_C) -g -O0 -o $(LAUNCHER) $(SRC_L)

clean:
	rm -f $(TARGET) $(LAUNCHER)

run: $(TARGET)
	./$(TARGET)

bench: $(TARGET) $(LAUNCHER)
	./$(LAUNCHER) ./$(TARGET)
