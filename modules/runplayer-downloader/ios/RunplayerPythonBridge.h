#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

int runplayer_python_init(const char *resourcePath,
                          const char *caCertPath,
                          const char * _Nullable updateArchivePath);
char *runplayer_python_resolve(const char *url);
char *runplayer_python_version(void);
char *runplayer_js_eval(const char * _Nullable script, double timeoutMs);

NS_ASSUME_NONNULL_END

