NVIM ?= nvim

.PHONY: test
test:
	$(NVIM) --headless -l tests/run.lua
