# ParkWait server

Home recorder for ParkWait on a Windows PC. It opens its port on the router with UPnP, answers over HTTPS with its own certificate, and needs a key from each person. It keeps live waits and history and learns from them.

- Install: `install.ps1` from an admin PowerShell. It prints the address and keys.
- Keys: `--add-key`, `--revoke-key`, `--keys`.
- Sources: ThemeParks.wiki, Queue-Times.com (Powered by Queue-Times.com), TouringPlans released files (personal use), Open-Meteo (weather data by Open-Meteo.com), US holidays.

Forecasts are estimates.
