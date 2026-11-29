# What .POSIX changes: .SHELLFLAGS defaults to -ec, except for a recipe line that starts with a hyphen.
# Run with POSIX=1 to add .POSIX.
ifdef POSIX
.POSIX:
endif
SHELL = $(LABDIR)/bin/sh
defaults:
	@echo "[$(.SHELLFLAGS)] [$(filter oneshell,$(.FEATURES))]"
strict:
	@false; echo reached-strict
lenient:
	-@false; echo reached-lenient
