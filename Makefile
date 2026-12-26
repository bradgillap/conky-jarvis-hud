.PHONY: lint test preview run stop

lint:
	scripts/lint-config.sh

test:
	scripts/lint-config.sh
	scripts/test-console.sh
	scripts/test-gui.sh

# Render both panels over the wallpaper inside Xvfb -> preview*.png
preview:
	scripts/preview.sh

run:
	scripts/start-panels.sh

# [c] bracket trick: the pattern cannot match this command line itself
stop:
	-pkill -f 'conk[y] -d -c .*conk[y]-.*\.conf'
	-pkill -x conky
