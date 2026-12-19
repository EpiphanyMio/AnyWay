import re
import unittest
from anyway.language import ENGLISH, resolve, tr


class LanguageTests(unittest.TestCase):
    def test_override_plural_and_user_data(self):
        self.assertEqual(resolve("en", "zh_CN"), "en")
        self.assertEqual(resolve("system", "zh-Hant"), "zh")
        self.assertEqual(resolve(None, "fr_FR"), "en")
        self.assertEqual(tr("{0} 个点", 1, language="en"), "1 point")
        self.assertEqual(tr("{0} 个点", 3, language="en"), "3 points")
        self.assertEqual(tr("{0} 个点", 0, language="zh"), "0 个点")
        self.assertEqual(tr("网络：{0} · {1}", "Name {1}", "A", language="en"), "Network · Name {1} · A")

    def test_catalog_placeholders(self):
        self.assertGreater(len(ENGLISH), 570)
        for source, translated in ENGLISH.items():
            self.assertTrue(translated.strip(), source)
            fmt = r"\{\d+\}|%\.\df"
            self.assertCountEqual(re.findall(fmt, source), re.findall(fmt, translated), source)
            self.assertNotRegex(translated, r"[\u4e00-\u9fff]")
