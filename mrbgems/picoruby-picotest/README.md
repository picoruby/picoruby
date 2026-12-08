## Usage

The runner is a CRuby script. It runs each test class on the target VM.

```ruby
require "picotest"
error_count = Picotest::Runner.new("/absolute/path/to/test_dir").run
exit 1 if 0 < error_count
```

Set the environment variable `RUBY` to the path of the target VM.
Add the `mrblib` directory of this gem to the load path of CRuby.

```console
RUBY=build/host/bin/picoruby \
  ruby -I mrbgems/picoruby-picotest/mrblib path/to/runner.rb
```

`Picotest::Runner#run` prints a summary and returns the number of errors.
`Picotest::Runner#print_errors` prints only the errors again.
Use it to repeat the errors after the last of many runners.

### Filtering by filename

```ruby
require "picotest"
Picotest::Runner.new("/absolute/path/to/test_dir", filter: "specific").run
```

The runner tests only the files whose name includes `specific`.

## How to write a test

- Any test file must end with `_test.rb`
- Any test method must start with `test_`

```ruby
require 'picotest'

class SampleTest < Picotest::Test
  def test_truethy
    assert(false) # => fail
  end

  def test_equal
    assert_equal(1, 1) # => pass
  end

  def test_not_equal
    assert_not_equal(1, 2) # => pass
  end

  def test_nil
    assert_nil(nil) # => pass
  end

  def test_raise
    assert_raise(StandardError) { raise StandardError } # => pass
    assert_raise(StandardError, "right message") do
      raise StandardError, "wrong message"
    end # => fail
  end
end
```

Do not call the runner in a test file. The runner loads the test file itself.

### Setup and Teardown

```ruby
require 'picotest'

class SampleTest < Picotest::Test
  def setup
    @http_client = Net::HTTPClient.new('http://example.com')
  end

  def teardown
    @http_client.close
  end

  def test_get
    api = API.new(@http_client)
    assert_equal('Hello, World!', api.get)
  end
end
```

### Stub and Mock

- `stub` is a method to stub a method of an instance
- `mock` is a method to mock a method of a class
- `stub_any_instance_of` is a method to stub a method of an instance
- `mock_any_instance_of` is a method to mock a method of an instance

```ruby
require 'picotest'

class SampleTest < Picotest::Test
  def test_stub
    http_client = Net::HTTPClient.new('http://example.com')
    stub(http_client).get('/') { 'Hello, World!' }
    api = API.new(http_client)
    assert_equal('Hello, World!', api.get)
  end
end
```

```ruby
require 'picotest'

class SampleTest < Picotest::Test
  def test_mock
    mock_any_instance_of(GPIO).read(2) { 1 } # Expect to be called with 2
    assert_equal(1, GPIO.new.read)
    # => fail because `GPIO#read` is called just once
  end
end
```

## Cross-platform

If you test on a different platform, you can use eg: `qemu-arm` to run the test.
In this case, set the environment variable `RUBY` to the full command that starts the `picoruby` binary.
(See `mrblib/picotest/runner.rb`)

```console
RUBY="qemu-arm build/arm-linux-gnueabihf/bin/picoruby" \
  ruby -I mrbgems/picoruby-picotest/mrblib path/to/runner.rb
```
