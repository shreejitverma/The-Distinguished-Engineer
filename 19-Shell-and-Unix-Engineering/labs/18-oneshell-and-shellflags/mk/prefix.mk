# Interior prefix characters: removed by make only when the basename of SHELL is a known POSIX shell name.
# Run with SH=path to choose SHELL.
SHELL = $(SH)
.ONESHELL:
all:
	@echo first
	@echo second
