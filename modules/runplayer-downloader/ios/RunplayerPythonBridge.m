#import "RunplayerPythonBridge.h"
#import <Python/Python.h>
#import <limits.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>

static int RPInitialized = 0;

static PyObject *runplayer_native_eval_js(PyObject *self, PyObject *args) {
    const char *script = NULL;
    double timeoutMs = 5000.0;
    if (!PyArg_ParseTuple(args, "s|d", &script, &timeoutMs)) return NULL;
    char *output = NULL;
    Py_BEGIN_ALLOW_THREADS
    output = runplayer_js_eval(script, timeoutMs);
    Py_END_ALLOW_THREADS
    PyObject *result = PyUnicode_FromString(output ? output : "__RUNPLAYER_JS_ERROR__null");
    if (output) free(output);
    return result;
}

static PyMethodDef RunplayerNativeMethods[] = {
    {"eval_js", runplayer_native_eval_js, METH_VARARGS, "Evaluate JavaScriptCore source"},
    {NULL, NULL, 0, NULL},
};

static struct PyModuleDef RunplayerNativeModule = {
    PyModuleDef_HEAD_INIT, "runplayer_native", NULL, -1, RunplayerNativeMethods,
    NULL, NULL, NULL, NULL,
};

static PyObject *PyInit_runplayer_native(void) {
    return PyModule_Create(&RunplayerNativeModule);
}

static int insert_sys_path(const char *path, Py_ssize_t index) {
    if (!path || !path[0]) return 0;
    PyObject *sysPath = PySys_GetObject("path");
    if (!sysPath) return -1;
    PyObject *entry = PyUnicode_FromString(path);
    if (!entry) return -1;
    int result = PyList_Insert(sysPath, index, entry);
    Py_DECREF(entry);
    return result;
}

int runplayer_python_init(const char *resourcePath,
                          const char *caCertPath,
                          const char *updateArchivePath) {
    if (RPInitialized) return 0;
    setenv("SSL_CERT_FILE", caCertPath, 1);
    PyImport_AppendInittab("runplayer_native", PyInit_runplayer_native);

    PyStatus status;
    PyPreConfig preconfig;
    PyConfig config;
    PyPreConfig_InitIsolatedConfig(&preconfig);
    preconfig.utf8_mode = 1;
    status = Py_PreInitialize(&preconfig);
    if (PyStatus_Exception(status)) return -1;

    PyConfig_InitIsolatedConfig(&config);
    config.write_bytecode = 0;
    char home[PATH_MAX];
    snprintf(home, sizeof(home), "%s/python", resourcePath);
    wchar_t *wideHome = Py_DecodeLocale(home, NULL);
    if (!wideHome) { PyConfig_Clear(&config); return -2; }
    status = PyConfig_SetString(&config, &config.home, wideHome);
    PyMem_RawFree(wideHome);
    if (PyStatus_Exception(status)) { PyConfig_Clear(&config); return -3; }
    status = PyConfig_Read(&config);
    if (PyStatus_Exception(status)) { PyConfig_Clear(&config); return -4; }
    status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) return -5;

    char appPackages[PATH_MAX];
    char app[PATH_MAX];
    snprintf(appPackages, sizeof(appPackages), "%s/app_packages", resourcePath);
    snprintf(app, sizeof(app), "%s/app", resourcePath);
    if (insert_sys_path(app, 0) != 0 ||
        insert_sys_path(appPackages, 0) != 0 ||
        insert_sys_path(updateArchivePath, 0) != 0) {
        if (PyErr_Occurred()) PyErr_Clear();
        return -6;
    }

    RPInitialized = 1;
    PyEval_SaveThread();
    return 0;
}

static char *call_string_function(const char *moduleName, const char *functionName,
                                  const char *argument) {
    PyGILState_STATE gil = PyGILState_Ensure();
    char *output = NULL;
    PyObject *module = PyImport_ImportModule(moduleName);
    if (module) {
        PyObject *function = PyObject_GetAttrString(module, functionName);
        if (function && PyCallable_Check(function)) {
            PyObject *result = argument
                ? PyObject_CallFunction(function, "s", argument)
                : PyObject_CallNoArgs(function);
            if (result) {
                const char *utf8 = PyUnicode_AsUTF8(result);
                if (utf8) output = strdup(utf8);
                Py_DECREF(result);
            }
        }
        Py_XDECREF(function);
        Py_DECREF(module);
    }
    if (PyErr_Occurred()) PyErr_Clear();
    PyGILState_Release(gil);
    return output;
}

char *runplayer_python_resolve(const char *url) {
    char *result = call_string_function("runplayer_extract", "resolve", url);
    return result ?: strdup("{\"ok\":false,\"error_kind\":\"runtime\",\"detail\":\"falha na ponte Python\"}");
}

char *runplayer_python_version(void) {
    PyGILState_STATE gil = PyGILState_Ensure();
    char *output = NULL;
    PyObject *module = PyImport_ImportModule("yt_dlp.version");
    if (module) {
        PyObject *version = PyObject_GetAttrString(module, "__version__");
        if (version) {
            const char *utf8 = PyUnicode_AsUTF8(version);
            if (utf8) output = strdup(utf8);
            Py_DECREF(version);
        }
        Py_DECREF(module);
    }
    if (PyErr_Occurred()) PyErr_Clear();
    PyGILState_Release(gil);
    return output ?: strdup("");
}
