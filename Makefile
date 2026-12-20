.PHONY: site pages
site:
	python3 site/build.py zwei.cesa.casa site/logo.svg dist/zwei-site.zip

pages: site
	sh site/pages.sh dist/zwei-site.zip
