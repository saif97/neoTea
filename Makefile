tests := $(wildcard tests/core_*.lua tests/ui_*.lua)
.PHONY: test lint hooks $(tests)
test:
	@$(MAKE) --no-print-directory --output-sync=target -j -k $(tests)

$(tests):
	@state=$$(mktemp -d) || exit 1; trap 'rm -rf "$$state"' EXIT; \
	echo "$@"; \
	XDG_STATE_HOME="$$state" XDG_CACHE_HOME="$$state" NVIM_LOG_FILE=/dev/null nvim --headless -u NONE -i NONE --noplugin --cmd 'set runtimepath^=.' -l "$@" 2>&1

lint:
	selene lua plugin tests

# Once per clone; its worktrees share the setting.
hooks:
	git config core.hooksPath .githooks
