import hashlib
import io
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import zipfile

from scripts import downloader


PAGE = "https://apkpure.net/example/dev.example/download/1.3"
APK = "https://d.apkpure.net/b/APK/dev.example?versionCode=103"
XAPK = "https://d.apkpure.net/b/XAPK/dev.example?versionCode=103"
APP = {"package": "dev.example", "version": "1.3", "versionCode": 103}


class Response(io.BytesIO):
    def __init__(self, url, body):
        super().__init__(body)
        self.url = url

    def geturl(self):
        return self.url


class ProviderTest(unittest.TestCase):
    def test_apkpure_ignores_bundle_other_build_and_offsite_link(self):
        links = [XAPK, APK.replace("103", "102"), APK.replace("d.apkpure.net", "elsewhere.test"), APK]
        body = "".join(f'<a href="{url}">Download</a>' for url in links).encode()
        with tempfile.TemporaryDirectory() as work, patch.object(
            downloader, "fetch", side_effect=[Response(PAGE, body), Response(APK, b"standalone APK")]
        ) as fetch:
            output = Path(work) / "example.apk"
            downloader.download_apkpure(PAGE, output, APP)
            fetch.assert_called_with(APK, referer=PAGE)
            self.assertEqual(output.read_bytes(), b"standalone APK")

    def test_provider_with_wrong_hash_falls_through(self):
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w") as archive:
            archive.writestr("AndroidManifest.xml", b"fixture")
        contents = buffer.getvalue()
        expected = hashlib.sha256(contents).hexdigest()
        providers = [{"type": "apkmirror", "page": "https://www.apkmirror.com/listing"},
                     {"type": "apkpure", "page": PAGE}]
        with tempfile.TemporaryDirectory() as work, patch.object(
            downloader, "download_apkmirror", side_effect=lambda _page, output: output.write_bytes(b"wrong")
        ), patch.object(
            downloader, "download_apkpure", side_effect=lambda _page, output, _entry: output.write_bytes(contents)
        ):
            output = Path(work) / "example.apk"
            result = downloader.fetch_apk("example", {**APP, "sha256": expected}, output, providers,
                                          SimpleNamespace(browser=False), {})
            self.assertEqual(result, expected)
            self.assertEqual(output.read_bytes(), contents)


if __name__ == "__main__":
    unittest.main()
