# A $(MAKE) reference anywhere in a .ONESHELL recipe marks the whole recipe recursive, so make -n runs it.
# Run with REC=1 to add the $(MAKE) line.
SHELL = $(LABDIR)/bin/sh
.ONESHELL:
all:
	echo first
	touch marker
ifdef REC
	$(MAKE) --version >/dev/null
endif
