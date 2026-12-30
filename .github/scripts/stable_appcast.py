"""Removes the nightly (tip) items from an appcast, in place.

generate_appcast keeps an item whose build it already knows, channel included, so a release whose build went out as a
nightly first would never be offered.
"""

import sys
import xml.etree.ElementTree as ET

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"


def main(path):
    ET.register_namespace("sparkle", SPARKLE)
    ET.register_namespace("dc", "http://purl.org/dc/elements/1.1/")
    tree = ET.parse(path)
    channel = tree.getroot().find("channel")
    for item in channel.findall("item"):
        if item.findtext(f"{{{SPARKLE}}}channel") == "tip":
            channel.remove(item)
    tree.write(path, xml_declaration=True, encoding="utf-8")


if __name__ == "__main__":
    main(sys.argv[1])
