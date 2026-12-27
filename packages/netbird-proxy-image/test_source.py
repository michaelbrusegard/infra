import re
import unittest
from pathlib import Path

DOCKERFILE = Path(__file__).with_name("Dockerfile")


class SourceTests(unittest.TestCase):
    def test_proxy_source_matches_base_image(self):
        text = DOCKERFILE.read_text()
        base = re.search(r"FROM docker\.io/netbirdio/reverse-proxy:([^@\s]+)", text)
        self.assertIsNotNone(
            base, "the runtime stage must build on netbirdio/reverse-proxy"
        )
        built = set(re.findall(r"[Vv]ersion=([^\s']+)-infra-images", text))
        self.assertEqual(
            built,
            {base.group(1)},
            "The proxy binary is built from pinned NetBird source, which Renovate does not move. "
            f"Pin the source tarball and its checksum to v{base.group(1)} and set the version "
            "labels to match the reverse-proxy base image.",
        )


if __name__ == "__main__":
    unittest.main()
