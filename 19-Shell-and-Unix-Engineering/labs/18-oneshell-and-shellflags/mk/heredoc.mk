# A here-document inside a recipe: it works only when one shell sees every line.
# Run with ONE=1 to add .ONESHELL and SH=path to choose SHELL.
SHELL = $(or $(SH),$(LABDIR)/bin/sh)
ifdef ONE
.ONESHELL:
endif
all:
	@cat > out.txt <<'EOT'
	line one
	  two spaces
		two tabs
	EOT
