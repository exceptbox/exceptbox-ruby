# frozen_string_literal: true

module Exceptbox
  # One background thread that sends events in batches, so a failing request
  # never waits on the network.
  #
  # - Bounded: past max_queue_size waiting events (an error storm), new ones
  #   are dropped instead of growing memory.
  # - Batched: sends up to batch_size events per HTTP request.
  # - Fork-safe: Puma/Unicorn workers each start their own thread lazily.
  # - Flushed at exit, so events from a process that is shutting down are sent.
  class AsyncQueue
    SHUTDOWN_TIMEOUT = 5

    def initialize(config)
      @config  = config
      @mutex   = Mutex.new
      @queue   = Queue.new
      @thread  = nil
      @pid     = nil
      @pending = 0 # queued or being sent; flush waits for zero
      @dropped = 0
    end

    def push(event_hash)
      ensure_thread!

      if @queue.size >= @config.max_queue_size
        @dropped += 1
        @config.logger&.warn("Queue full, dropped #{@dropped} event(s) so far") if (@dropped % 100) == 1
        return false
      end

      @mutex.synchronize { @pending += 1 }
      @queue << event_hash
      true
    end

    # Waits until everything queued has been sent (at exit, and in tests).
    def flush(timeout: SHUTDOWN_TIMEOUT)
      deadline = clock + timeout
      sleep 0.01 until @mutex.synchronize { @pending.zero? } || clock > deadline
    end

    # Sends what is queued, then stops the thread (used by Exceptbox.reset!).
    def shutdown(timeout: 1)
      flush(timeout: timeout)
      @thread&.kill
      @thread = nil
    end

    def size
      @queue.size
    end

    private

    def ensure_thread!
      return if @pid == Process.pid && @thread&.alive?

      @mutex.synchronize do
        return if @pid == Process.pid && @thread&.alive?

        if @pid && @pid != Process.pid # forked: the parent's events aren't ours
          @queue = Queue.new
          @pending = 0
        end
        @pid = Process.pid
        @thread = Thread.new { run }
        @thread.name = "exceptbox-delivery" if @thread.respond_to?(:name=)
        @thread.report_on_exception = false
        register_at_exit
      end
    end

    def run
      loop do
        batch = [@queue.pop]
        begin
          batch << @queue.pop(true) while batch.size < @config.batch_size
        rescue ThreadError
          # queue emptied while filling the batch
        end
        Delivery.deliver(batch, @config)
      rescue *Exceptbox::INTERNAL_ERRORS => e
        @config.logger&.error("Delivery thread error: #{e.class}: #{e.message}")
      ensure
        @mutex.synchronize { @pending -= batch.size } if batch
      end
    end

    def register_at_exit
      return if @at_exit_registered

      @at_exit_registered = true
      at_exit { flush }
    end

    def clock
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
