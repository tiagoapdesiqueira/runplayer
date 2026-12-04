"""yt-dlp YouTube challenge provider backed by the app's JavaScriptCore."""
import runplayer_native

from yt_dlp.extractor.youtube.jsc._builtin.ejs import EJSBaseJCP
from yt_dlp.extractor.youtube.jsc.provider import (
    JsChallengeProviderError,
    register_preference,
    register_provider,
)


@register_provider
class RunPlayerJavaScriptCoreJCP(EJSBaseJCP):
    PROVIDER_NAME = "runplayer-javascriptcore"
    PROVIDER_VERSION = "1.0.0"
    BUG_REPORT_LOCATION = "https://github.com/yt-dlp/yt-dlp/issues"
    JS_RUNTIME_NAME = "JavaScriptCore"

    def is_available(self):
        return self._available

    def _run_js_runtime(self, stdin, /):
        result = runplayer_native.eval_js(stdin, 10000)
        marker = "__RUNPLAYER_JS_ERROR__"
        if result.startswith(marker):
            raise JsChallengeProviderError(result[len(marker):])
        return result.strip()


@register_preference(RunPlayerJavaScriptCoreJCP)
def _prefer_runplayer_jsc(provider, requests):
    return 1000
