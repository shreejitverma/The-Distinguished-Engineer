# SHELL with an argument: fine with one shell per line, an ENOENT under .ONESHELL.
# Run with ONE=1 to add .ONESHELL.
SHELL = $(LABDIR)/bin/sh -e
ifdef ONE
.ONESHELL:
endif
all:
	@echo hi
	@false; echo survived
