"""Run: python3 test_app.py  (no network)."""
import app

years = app.year_map(["Eyes (2026)", "Kerala Crime Files", "Dup (2020)", "Dup (2024)", "Thalavan 2024"])
assert years == {"eyes": "2026"}, years  # no-year, ambiguous and unbracketed titles skipped

assert app.add_year("Eyes.S01.1080p.SONYLIV.WEB-DL-KCx", years) == "Eyes.2026.S01.1080p.SONYLIV.WEB-DL-KCx"
assert app.add_year("Eyes S01E03 720p", years) == "Eyes.2026 S01E03 720p"
assert app.add_year("Eyes.2026.S01.1080p", years) == "Eyes.2026.S01.1080p"  # already has it
assert app.add_year("Eyes.Wide.Shut.1999.1080p", years) == "Eyes.Wide.Shut.1999.1080p"  # movie, no marker
assert app.add_year("Red.Eyes.S01.1080p", years) == "Red.Eyes.S01.1080p"  # other show
assert app.add_year("Kerala.Crime.Files.S02.1080p", years) == "Kerala.Crime.Files.S02.1080p"

xml = "<channel><title>TmGHuB.org</title><item><title>Eyes.S01.DD+5.1 &amp; x</title></item></channel>"
assert app.rewrite(xml, years) == "<channel><title>TmGHuB.org</title><item><title>Eyes.2026.S01.DD+5.1 &amp; x</title></item></channel>"

assert app.YEAR_RE.sub("", "Eyes 2026") == "Eyes" and app.YEAR_RE.sub("", "Eyes (2026)") == "Eyes"
assert not app.YEAR_RE.search("Kerala Crime Files")
print("ok")
