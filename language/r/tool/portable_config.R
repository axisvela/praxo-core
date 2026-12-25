portable_source_paths <- vapply(sys.frames(), function(frame) {
  value <- get0("ofile", envir = frame, inherits = FALSE)
  if (is.character(value) && length(value) == 1L) value else ""
}, character(1))
portable_source_dir <- dirname(normalizePath(tail(
  portable_source_paths[basename(portable_source_paths) == "portable_config.R"], 1L)))
for (portable_file in c("config_parse.R", "config_schema.R", "config_legacy.R")) {
  source(file.path(portable_source_dir, "..", "R", portable_file))
}
