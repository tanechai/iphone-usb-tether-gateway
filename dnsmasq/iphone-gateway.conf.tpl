interface=${LAN_IF}
bind-interfaces
except-interface=lo
no-hosts
no-resolv
domain-needed
bogus-priv

# Upstream DNS servers
${DNS_SERVER_LINES}

# DHCP configuration
dhcp-range=${DHCP_RANGE_START},${DHCP_RANGE_END},${DHCP_LEASE_TIME}
dhcp-option=option:router,${LAN_GATEWAY_IP}
dhcp-option=option:dns-server,${LAN_GATEWAY_IP}
dhcp-authoritative

log-facility=${DNSMASQ_LOG}
