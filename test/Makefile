# The Tiny Tapeout gate-level action calls `make clean` and `GATES=yes make`.
# It reads the result from results.xml. Everything else is in run.py.
ifeq ($(GATES),yes)
all:
	python3 run.py gl
else
all:
	python3 run.py sim
endif

clean:
	rm -f results.xml

.PHONY: all clean
