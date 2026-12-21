module IoT
  # The messages that the receiver has not accepted yet, oldest first. The
  # store keeps them over a power failure.
  #
  # The application calls next_entry, sends the entry with a Transport, and
  # calls finish:
  #
  #   if entry = outbox.next_entry(now)
  #     result, detail = transport.deliver(entry)
  #     outbox.finish(entry, result, now_after_send)
  #   end
  #
  # Each entry has a "key", a UUID. Send the same key again in a retry, so
  # that a receiver can find a message that it received two times.
  class Outbox
    # A long network failure must not fill the memory
    MAX_ENTRIES = 20

    # store: an object with load (returns an Array, or nil) and save(entries),
    #        such as a JsonFile
    # new_key: a Proc that returns a new key. The default is Random.uuid.
    def initialize(store, max_entries: MAX_ENTRIES, new_key: nil, backoff: nil)
      @store = store
      @max_entries = max_entries
      @new_key = new_key
      @backoff = backoff || Backoff.new
      @entries = valid_entries(store.load)
    end

    def size
      @entries.size
    end

    # message: a Hash with String keys. The entry is a copy with a new "key".
    # Return the entry.
    def add(message)
      entry = { "key" => new_key }
      keys = message.keys
      i = 0
      while i < keys.size
        name = keys[i]
        entry[name] = message[name] unless name == "key"
        i += 1
      end
      @entries << entry
      @entries.shift while @max_entries < @entries.size
      save
      entry
    end

    # Return the entry to send now, or nil
    def next_entry(now)
      @backoff.ready?(now) ? @entries[0] : nil
    end

    # result: :ok, :retry or :give_up (see Transport)
    # now: the time after the request, because a request can take a minute
    def finish(entry, result, now)
      if result == :retry
        @backoff.fail(now)
      else
        @backoff.reset
        remove(entry["key"])
        save
      end
    end

    private

    def new_key
      new_key = @new_key
      new_key ? new_key.call : Random.uuid
    end

    def save
      @store.save(@entries)
    end

    def remove(key)
      i = 0
      while i < @entries.size
        if @entries[i]["key"] == key
          @entries.delete_at(i)
          return
        end
        i += 1
      end
    end

    # A damaged file must not stop the program
    def valid_entries(loaded)
      # @type var entries: Array[entry]
      entries = []
      return entries unless loaded.is_a?(Array)
      i = 0
      while i < loaded.size
        entry = loaded[i]
        entries << entry if entry.is_a?(Hash) && entry["key"].is_a?(String)
        i += 1
      end
      entries
    end
  end
end
