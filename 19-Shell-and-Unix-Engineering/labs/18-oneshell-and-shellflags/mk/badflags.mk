# .SHELLFLAGS must end in -c: with -e alone the shell takes the recipe as the name of a script file.
SHELL = $(LABDIR)/bin/sh
.ONESHELL:
.SHELLFLAGS = -e
all:
	@echo ran > ranfile
