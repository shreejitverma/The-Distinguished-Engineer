# The same recipe with a leading hyphen, which tells make to ignore the recipe's exit status.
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
	-@false
	@echo reached
