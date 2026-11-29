# Which recipe lines make echoes: with .ONESHELL the prefix on the first line governs the whole recipe.
# Run with ONE=1 to add .ONESHELL.
SHELL = $(LABDIR)/bin/sh
ifdef ONE
.ONESHELL:
endif
all:
	echo one
	@echo two
