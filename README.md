The application manager for this project
https://github.com/Frontrider/minimal-self-host

# App manager

A simple application to deploy software to a computer running in your home.
Intended to be as simple as I can make it, while still being powerful.

Differences between this and other software I could find, the things I consider my improvements:
- Synology: I don't repackage anything for my own use. Everything comes from public sources, preferably the latest docker image. Some modification is done to get autoconfiguration to work.
- Caprover: More stable. One docker compose up can do it on any computer,s then it also tears itself down cleanly.
- Coolify: Closest to what I have, but too business/tech people focused to be viable for this. Gets too complicated, the gui here is simplified while providing a similar kind of automation.

# Domain support

Every service is deployed behind the same domain, on either a subpath or a separate port. 
Subdomains are explicitly not supported. I also see some companies cutting down on them to lower costs so it may be a trend. 

Anywherelan, noip etc. does not support subdomains while being some of the easier free options to use in your home, so the service has been adjusted for those.
It also means that you only need to set up 1 domain, instead of several subdomains.