# Two recipe lines that report which shell ran them, the shell variable they set, and the directory.
# Run with ONE=1 to add .ONESHELL.
SHELL = $(LABDIR)/bin/sh
.SILENT:
ifdef ONE
.ONESHELL:
endif
all:
	x=1; cd /; echo "A pid=$$$$ x=[$$x] cwd=$$(pwd -P)"
	echo "B pid=$$$$ x=[$$x] cwd=$$(pwd -P)"
