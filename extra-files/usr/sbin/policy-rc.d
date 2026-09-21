#!/bin/sh
# REF: https://people.debian.org/~hmh/invokerc.d-policyrc.d-specification.txt
#   > Most Debian systems will not have this script as the need for a policy layer
#   > is not very common. Most people using chroot jails just need an one-line
#   > script which returns an exit status of 101 as the jailed
#   > /usr/sbin/policy-rc.d script.
exit 101
