import pathlib
import subprocess
import sys
import tempfile
import unittest

FEED = """<?xml version='1.0' encoding='utf-8'?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0"><channel><title>Kage</title>
<item><title>2.9.0</title><sparkle:version>1</sparkle:version></item>
<item><title>2.9.1</title><sparkle:version>2</sparkle:version><sparkle:channel>tip</sparkle:channel></item>
</channel></rss>"""


class StableAppcastTest(unittest.TestCase):
    def test_a_build_known_as_a_nightly_can_still_become_a_release(self):
        with tempfile.TemporaryDirectory() as folder:
            feed = pathlib.Path(folder, "appcast.xml")
            feed.write_text(FEED)
            script = pathlib.Path(__file__).with_name("stable_appcast.py")
            subprocess.run([sys.executable, script, feed], check=True)
            left = feed.read_text()
        self.assertIn("2.9.0", left)
        self.assertIn("sparkle:version", left)
        self.assertNotIn("2.9.1", left)

    def test_the_release_job_starts_from_the_feed_without_nightlies(self):
        workflow = pathlib.Path(__file__).parents[1].joinpath("workflows/main.yml").read_text()
        job = workflow.split("\n  publish-stable:")[1].split("\n  publish:")[0]
        self.assertLess(job.index("stable_appcast.py"), job.index("./bins/generate_appcast"))


if __name__ == "__main__":
    unittest.main()
