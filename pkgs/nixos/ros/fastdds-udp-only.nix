# FastDDS participant profile without the shared-memory transport. SHM
# segments are not accessible across Unix users, which silently breaks data
# delivery between ROS 2 participants of different users (discovery still
# works, so topics appear but carry no samples). Loopback UDP works for any
# local participant.
{ pkgs }:
pkgs.writeText "fastdds-udp-only-profile.xml" ''
  <?xml version="1.0" encoding="UTF-8" ?>
  <profiles xmlns="http://www.eprosima.com/XMLSchemas/fastRTPS_Profiles">
    <transport_descriptors>
      <transport_descriptor>
        <transport_id>udp_only</transport_id>
        <type>UDPv4</type>
      </transport_descriptor>
    </transport_descriptors>
    <participant profile_name="udp_only_participant" is_default_profile="true">
      <rtps>
        <userTransports>
          <transport_id>udp_only</transport_id>
        </userTransports>
        <useBuiltinTransports>false</useBuiltinTransports>
      </rtps>
    </participant>
  </profiles>
''
