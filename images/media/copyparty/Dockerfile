FROM copyparty/ac:1.20.28
# Enhanced video player extension for copyparty's web UI.
ADD https://raw.githubusercontent.com/techcaotri/copyparty-video-plugin/522ce4c2670797b453b5a230f06b17ef79062a39/videojs-enhanced.js /videojs-enhanced.js
COPY fix-permissions.sh /fix-permissions.sh
COPY config /cfg
RUN chmod 755 /fix-permissions.sh && mkdir -p /cfg/hist
ENV PRTY_CONFIG=/cfg/root.conf
