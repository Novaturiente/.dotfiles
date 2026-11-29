"""Run: python3 test_app.py  (no network)."""
import app

PAGE = """
<a class="skyblue-button" href="magnet:?xt=urn:btih:DDA5C6BC1625737268BE6DFC4545FD83A377F77F&amp;dn=www.1TamilMV.io%20-%20Mookuthi%20Amman%202%20%282026%29%20Tamil%20-%201080p%20-%206GB.mkv&amp;xl=6597446638&amp;tr=udp%3A%2F%2Fx">
<a href='magnet:?xt=urn:btih:dda5c6bc1625737268be6dfc4545fd83a377f77f&amp;dn=dup.mkv'>
<a href="magnet:?xt=urn:btih:aaaa&amp;dn=www.1TamilMV.fi%20-%20Campus%20Drivers%20%282026%29%20S01%20EP%20%2801-06%29%20-%20720p.mkv">
<a href="magnet:?xt=urn:btih:bbbb">
"""

rels = app.parse_magnets(PAGE)
assert len(rels) == 2, rels  # duplicate hash and nameless magnet dropped
m, tv = rels
assert m["title"] == "Mookuthi Amman 2 (2026) Tamil - 1080p - 6GB", m["title"]
assert m["hash"] == "dda5c6bc1625737268be6dfc4545fd83a377f77f"
assert m["size"] == 6597446638 and m["cat"] == 2000
assert tv["title"].startswith("Campus Drivers (2026) S01") and tv["cat"] == 5000 and tv["size"] == 0

xml = app.torznab([dict(m, details="https://x/t/1", date="2026-11-08T10:00:00Z")])
assert "&amp;dn=" in xml and "<size>6597446638</size>" in xml and 'value="5000"' not in xml
links = app._topic_links('<a href="https://w/index.php?/forums/topic/183-0/"><a href="https://w/index.php?/forums/topic/9-show-s01/">')
assert links == ["https://w/index.php?/forums/topic/9-show-s01/"], links
print("ok")
