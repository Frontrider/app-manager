FROM alpine:3.22
# Enhanced video player extension for copyparty's web UI.
ADD https://raw.githubusercontent.com/techcaotri/copyparty-video-plugin/522ce4c2670797b453b5a230f06b17ef79062a39/videojs-enhanced.js /videojs-enhanced.js
COPY fix-permissions.sh /fix-permissions.sh
ENTRYPOINT ["/bin/sh", "/fix-permissions.sh"]
CMD ["/data", "/cfg"]
