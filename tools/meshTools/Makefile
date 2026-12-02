# these are the default paths where minta is installed with `make install`
ifndef MINTA
MINTA=/usr/local/include
endif

ifndef MINTA_BIN
MINTA_BIN=/usr/local/lib
endif

all: codegen
	gcc -I "$(MINTA)" -I out out/main.c -L"$(MINTA_BIN)" -lminta "$(MINTA_BIN)/nipa.hdll" -o meshtools

codegen:
	haxe meshtools.hxml -D no-compilation

