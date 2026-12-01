# Alternative Ruby implementation release draft

## Participants

Andrei Makarov

## Effects

The checkout can build two variants of Polyrun for review. JRuby can install the Java platform package without building a C extension. TruffleRuby Native installs the source gem and builds the C coverage merger.

The compatibility checks cover installed sharding, worker interruption and timeouts, and test artifact reports. The Spinel check runs a compiled shard worker that uses the legacy partition code.

## Source

- [Implementation and validation](../issues/20261201172900_alternative-ruby-implementations.md)
