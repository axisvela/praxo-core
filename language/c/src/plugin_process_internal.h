#ifndef PRAXO_PLUGIN_PROCESS_INTERNAL_H
#define PRAXO_PLUGIN_PROCESS_INTERNAL_H

#include "praxo_plugin_process.h"

int px_plugin_process_is_active(const PxPluginProcess *host);
#ifdef _WIN32
void px_plugin_process_windows_set_fail_stage(int stage);
#endif

#endif
