# Options in .SHELLFLAGS before -c: -x traces, -o pipefail changes the status of a pipeline.
# Run with FLAGS='...'.
SHELL = $(LABDIR)/bin/sh
.SILENT:
.ONESHELL:
.SHELLFLAGS = $(FLAGS)
all:
	echo traced-marker
	false | true
	echo reached
