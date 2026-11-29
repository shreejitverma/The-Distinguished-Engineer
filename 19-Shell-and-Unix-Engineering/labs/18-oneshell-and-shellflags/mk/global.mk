# .ONESHELL as a target with a prerequisite is still global: it applies to every recipe in the make run.
SHELL = $(LABDIR)/bin/sh
.SILENT:
all:
	cd /
	echo "B cwd=$$(pwd -P)"
.ONESHELL: other
other: ;
