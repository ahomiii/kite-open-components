// VideoTools/ffmpeg is FFmpeg's ffmpeg and ffprobe in one program (they share nearly all their code):
// it is the tool it was started as. build-video-tools.sh links it and makes the ffprobe symlink.
#include <string.h>

int ffmpeg_main(int argc, char **argv);
int ffprobe_main(int argc, char **argv);

int main(int argc, char **argv) {
    const char *path = argc > 0 ? argv[0] : "", *slash = strrchr(path, '/');
    return strcmp(slash ? slash + 1 : path, "ffprobe") ? ffmpeg_main(argc, argv) : ffprobe_main(argc, argv);
}
