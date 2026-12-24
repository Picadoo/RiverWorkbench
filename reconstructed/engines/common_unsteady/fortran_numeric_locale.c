/* MinGW libgfortran saves the pointer from setlocale(LC_NUMERIC, NULL)
 * across a second setlocale call during formatted reads and writes. UCRT
 * invalidates that pointer. Preserve the query result until the next query
 * on this thread. The linker wraps only the import in the static executable.
 */
#include <locale.h>
#include <string.h>

typedef char *(__cdecl *locale_fn)(int, const char *);
extern locale_fn __real___imp_setlocale;

static char * __cdecl stable_numeric_locale(int category, const char *name)
{
    static _Thread_local char saved[512];
    char *result = __real___imp_setlocale(category, name);
    if (category != LC_NUMERIC || name || !result) return result;

    size_t length = strlen(result);
    if (length >= sizeof saved) return NULL;
    memcpy(saved, result, length + 1);
    return saved;
}

locale_fn __wrap___imp_setlocale = stable_numeric_locale;
