# .SHELLFLAGS is an ordinary variable, so a target-specific value changes the shell options for one target only.
SHELL = $(LABDIR)/bin/sh
.ONESHELL:
strict: .SHELLFLAGS = -ec
strict:
	@false
	@echo reached-strict
loose:
	@false
	@echo reached-loose
