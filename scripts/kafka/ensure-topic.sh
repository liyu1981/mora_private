#!/bin/bash

if [ -z "$1" ]; then
  echo "Usage: $0 <topic> [partitions] [replication_factor]"
  exit 1
fi

topic=$1
partitions=${2:-2}
replication_factor=${3:-1}

echo "Creating topic ${topic} with ${partitions} partitions and replication factor ${replication_factor}"

docker exec mora_private-kafka-1 /opt/kafka/bin/kafka-topics.sh --if-not-exists --bootstrap-server localhost:9092 --create --topic ${topic} -partitions ${partitions} --replication-factor ${replication_factor}
