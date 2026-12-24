#define _CRT_SECURE_NO_WARNINGS
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

/*
 * Dynamic loader adapter for Hec.Dss.Native.dll (located in ../bin64/ relative
 * to x64/RasUnsteady.exe or on PATH). Avoids static PE import linkage so that
 * standalone runs without DSS dependencies succeed cleanly.
 */

static HMODULE g_dss_dll = NULL;
static int g_dss_probed = 0;

static void try_load_dss_dll(void) {
    if (g_dss_probed) return;
    g_dss_probed = 1;

    char exe_dir[MAX_PATH] = {0};
    DWORD n = GetModuleFileNameA(NULL, exe_dir, MAX_PATH);
    if (n > 0 && n < MAX_PATH) {
        char *slash = strrchr(exe_dir, '\\');
        if (slash) {
            *slash = '\0';
            char cand[MAX_PATH];
            snprintf(cand, sizeof(cand), "%s\\Hec.Dss.Native.dll", exe_dir);
            g_dss_dll = LoadLibraryExA(cand, NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
            if (!g_dss_dll) {
                snprintf(cand, sizeof(cand), "%s\\..\\bin64\\Hec.Dss.Native.dll", exe_dir);
                g_dss_dll = LoadLibraryExA(cand, NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
            }
        }
    }
}

int32_t un_dss_is_available(void) {
    try_load_dss_dll();
    return g_dss_dll ? 1 : 0;
}

void un_dss_set_message_level(int32_t level) {
    /* The adapter does not implement DSS logging. Only load the optional
       runtime for an explicit availability query, never for a no-op. */
    (void)level;
}
