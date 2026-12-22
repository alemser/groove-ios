.PHONY: hooks

# Run again when scripts/git-hooks/ changes: git runs the installed copies.
hooks:
	mkdir -p "$$(git rev-parse --git-path hooks)"
	for hook in post-checkout post-merge post-rewrite; do \
		install -m 0755 scripts/git-hooks/regenerate-project "$$(git rev-parse --git-path hooks)/$$hook" || exit 1; \
	done
