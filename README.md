# Status Light™  <img align="left" src="./images/statuslight_x48.png" style="height:1em" alt="Status Light">
Status Light™ is a collection of tools and concepts for light-weight summary displays of multiple status signals, similar to status lights.

[![LICENSE](https://img.shields.io/github/license/sgrottel/status-light)](./LICENSE)

Its goal is to provide a simple and easy overview, like "All is Ok," or "There is something wrong."
It's not aiming to provide detailed status information.
It can defer to other sources for that.

## Terminology
A **source** is anything that reports a status, e.g. a service, a machine, a device, or a sensor.
Each source pushes **events**, each carrying one status value.
The **signal** represents a source within Status Light™: its current status, derived from the last received event and the time since it arrived.

## Status Signals
A status signal is information of one source about its status.
A source typically is a service, a machine, a device, or a sensor.

Status is defined as:

0. ⚫ Black  -- usually meaning there is no information
1. ⚪ Grey  -- usually meaning there is unspecific or neutral information available
2. 🟢 Green  -- usually meaning the source is all ok 
3. 🟡 Yellow  -- usually meaning the source is in an unchecked warning state
4. 🔴 Red  -- usually meaning the source is in an error state.

Meanings of the different colors might vary for different sources.

Status signal information is assumed to be pushed into the service's storage by the sources.
This project's implementations usually will not pull and collect information.

When evaluating a signal's status, the time the last status signal event was pushed into the storage is important as well.
Missing status signal events can change the reported status from the last pushed status, e.g. when a device is no longer sending in status, its signal can change to yellow (a warning) or red (an error), to call for attention and investigation.

## Integration
Status Light™ can be shown in home screen and lock screen widgets on Android, iPad, and iPhone, using free third-party apps.
See [Integration.md](./Integration.md) for instructions.

## Alternatives
This project is specifically aiming for the minimal display use case in small to medium-scale scenarios.
It might not be what you are looking for.
There are many alternatives to consider:

* [Healthchecks.io](https://healthchecks.io/) -- push-based heartbeat monitoring, closest to this project's concept
* [Uptime Kuma](https://github.com/louislam/uptime-kuma) -- self-hosted uptime monitoring, including push monitors
* [InfluxDB](https://www.influxdata.com/)
* [SolarWinds Loggly](https://www.loggly.com/)
* [Microsoft Azure Logs](https://docs.microsoft.com/en-us/azure/azure-monitor/logs/data-platform-logs)
* [Amazon CloudWatch Logs](https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs)
* etc.

## Open Source License
All content of this project is provided freely as open source under the [terms of the Apache License v2](./LICENSE):
> Copyright SGrottel (https://sgrottel.de)
>
> Licensed under the Apache License, Version 2.0 (the "License");
> you may not use this file except in compliance with the License.
> You may obtain a copy of the License at
>
> http://www.apache.org/licenses/LICENSE-2.0
>
> Unless required by applicable law or agreed to in writing, software
> distributed under the License is distributed on an "AS IS" BASIS,
> WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
> See the License for the specific language governing permissions and
> limitations under the License.
