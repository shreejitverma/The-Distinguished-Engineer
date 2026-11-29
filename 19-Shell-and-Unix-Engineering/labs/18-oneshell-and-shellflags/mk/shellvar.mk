# The make variable SHELL and the SHELL environment variable are separate things.
# Run with EXPORT=1 to export the make variable to recipes.
SHELL = $(LABDIR)/bin/sh
ifdef EXPORT
export SHELL
endif
all:
	@echo "make=$(notdir $(SHELL)) env=$$SHELL"
