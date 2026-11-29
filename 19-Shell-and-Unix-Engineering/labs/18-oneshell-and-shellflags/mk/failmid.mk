# A failing command on the first line of a .ONESHELL recipe, followed by a second line.
# Run with POSIX=1 for .POSIX and FLAGS='...' for .SHELLFLAGS.
ifdef POSIX
.POSIX:
endif
SHELL = $(LABDIR)/bin/sh
.ONESHELL:
ifdef FLAGS
.SHELLFLAGS = $(FLAGS)
endif
all:
	@false
	@echo reached
