import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("verify_tests", Path(__file__).resolve().parents[1] / "verify-tests.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class CompletionTests(unittest.TestCase):
    def test_requires_a_nonempty_completion_report(self):
        self.assertFalse(module.completed(""))
        self.assertFalse(module.completed("Suite NativeVisibilityTests started."))
        self.assertFalse(module.completed("Test run with 0 tests passed after 0.01 seconds."))

    def test_rejects_an_unfinished_suite_even_if_another_bundle_passed(self):
        output = "Test run started.\nSuite Core started.\nSuite Core passed after 1 second.\nTest run with 2 tests in 1 suite passed after 1 second.\nTest run started.\nSuite Native started."
        self.assertFalse(module.completed(output))

    def test_accepts_both_supported_summary_formats(self):
        self.assertTrue(module.completed("Test run started.\nTest run with 2 tests passed after 1 second."))
        self.assertTrue(module.completed("Test run started.\nSuite Core started.\nSuite Core passed after 1 second.\nTest run with 2 tests in 1 suite passed after 1 second."))

    def test_a_skipped_native_test_does_not_satisfy_the_required_check(self):
        summary = "Test run started.\nTest run with 1 test in 1 suite passed after 0.01 seconds."
        self.assertFalse(module.completed("Test native() skipped.\n" + summary, "native"))
        self.assertTrue(module.completed("Test native() passed after 0.01 seconds.\n" + summary, "native"))

    def test_rejects_a_second_run_that_exits_before_starting_any_suite(self):
        output = "Test run started.\nTest run with 2 tests passed after 1 second.\nTest run started."
        self.assertFalse(module.completed(output))

    def test_repeated_suite_names_require_matching_completion_counts(self):
        output = "Test run started.\nSuite Common started.\nSuite Common passed after 1 second.\nTest run with 2 tests passed after 1 second.\nTest run started.\nSuite Common started.\nTest run with 2 tests passed after 1 second."
        self.assertFalse(module.completed(output))

    def test_filtered_empty_bundles_still_require_an_explicit_complete_report(self):
        self.assertFalse(module.completed("", allow_empty=True))
        self.assertFalse(module.completed("Test run started.", allow_empty=True))
        self.assertTrue(module.completed("Test run started.\nTest run with 0 tests passed after 0.01 seconds.", allow_empty=True))


if __name__ == "__main__":
    unittest.main()
