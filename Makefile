.PHONY: setup lint test preview run stop

# First run on a new machine: check config.lua against the hardware and
# create keys.lua from the template if it does not exist yet.
setup: lint
	@if [ -f keys.lua ]; then \
		echo "keys.lua exists — add or remove services there (template: keys.example.lua)"; \
	else \
		cp keys.example.lua keys.lua; \
		echo "created keys.lua from keys.example.lua (gitignored) — fill in what you use"; \
	fi
	@echo "panels: $$(scripts/panel-list.sh | tr '\n' ' ')"
	@echo "next: make preview   (render over the wallpaper -> preview*.png)"
	@echo "      make run       (start the HUD; make stop stops it)"

lint:
	scripts/lint-config.sh

test:
	scripts/lint-config.sh
	scripts/test-console.sh
	scripts/test-gui.sh

# Render every panel over the wallpaper inside Xvfb -> preview*.png
preview:
	scripts/preview.sh

run:
	scripts/start-panels.sh

# [c] bracket trick: the pattern cannot match this command line itself
stop:
	-pkill -f 'conk[y] -d -c .*conk[y]-.*\.conf'
	-pkill -x conky
