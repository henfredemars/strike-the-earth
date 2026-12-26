FROM docker.io/library/debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive \
    DISPLAY=:99 \
    HOME=/opt/df-home \
    LANG=C.UTF-8 \
    TERM=xterm \
    LIBGL_ALWAYS_SOFTWARE=1 \
    DFHACK_DISABLE_CONSOLE=1 \
    DFHACK_PORT=5000

RUN apt-get update && apt-get install -y --no-install-recommends \
      bzip2 ca-certificates tini procps xz-utils \
      libsdl2-2.0-0 libsdl2-image-2.0-0 libgl1 libegl1 libgl1-mesa-dri libglx-mesa0 \
      xvfb openbox x11vnc novnc websockify xdotool \
      imagemagick tesseract-ocr tesseract-ocr-eng chafa \
      x11-utils x11-xserver-utils fonts-dejavu-core \
    && rm -rf /var/lib/apt/lists/*

# Dwarf Fortress Classic 53.18 and matching DFHack 53.18-r1.
# Tarballs are vendored locally and checksum-verified before build by bin/df-build.
ADD vendor/df_53_18_linux.tar.bz2 /opt/df/
ADD vendor/dfhack-53.18-r1-Linux-64bit.tar.bz2 /opt/df/

RUN chmod +x /opt/df/dwarfort /opt/df/dfhack /opt/df/dfhack-run \
    && mv /opt/df/data/init /opt/df/data/init.defaults \
    && mkdir -p /opt/df/data/init /opt/df/dfhack-config /opt/df/save \
                /opt/df-home /opt/df-run /opt/df-logs /opt/df-scripts \
    && printf '%s\n' '{"allow_remote": false, "port": 5000}' > /opt/df/dfhack-config/remote-server.json

COPY container/entrypoint.sh /opt/df-container/entrypoint.sh
COPY container/openbox-rc.xml /opt/df-container/openbox-rc.xml
RUN chmod 0755 /opt/df-container/entrypoint.sh

WORKDIR /opt/df
EXPOSE 6080

ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/opt/df-container/entrypoint.sh"]
