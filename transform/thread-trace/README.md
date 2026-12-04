# Thread trace timing gaps

GitHub workflow attempts can have a terminal outcome without an exact completion clock. The last job's completion is a lower bound and GitHub's update clock is mutable. Neither supplies the attempt's execution end. Skipped jobs have no worker execution interval. Thread Details leaves these spans unmeasured, and their expected absence does not count as a timing gap for Plow or Plant.

Missing clocks on other job records, reversed measured clocks, and incomplete agent runs still contribute timing gaps. A PR watch uses its own observed clocks to measure agent blocking. The attempt and job spans give context for that wait when their clocks are available.
