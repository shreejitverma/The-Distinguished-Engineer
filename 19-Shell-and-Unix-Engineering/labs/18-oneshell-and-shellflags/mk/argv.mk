# SHELL is a program that only prints its argument vector, so the output is exactly what make built.
# Run with ONE=1 for .ONESHELL and FLAGS='...' for .SHELLFLAGS.
SHELL = $(LABDIR)/argvshell
.SILENT:
ifdef ONE
.ONESHELL:
endif
ifdef FLAGS
.SHELLFLAGS = $(FLAGS)
endif
all:
	echo one
	echo two
