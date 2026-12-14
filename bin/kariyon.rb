#!/usr/bin/env ruby

path = File.expand_path(__FILE__)
path = File.expand_path(File.readlink(path)) while File.symlink?(path)
dir = File.expand_path('../..', path)
$LOAD_PATH.unshift(File.join(dir, 'app/lib'))
ENV['BUNDLE_GEMFILE'] ||= File.join(dir, 'Gemfile')

Dir.chdir(dir)
# cron の行は標準エラーを捨てる。gem の入れ忘れなど、読み込みで落ちた理由は logger で syslog に残す。
begin
  require 'kariyon'
rescue LoadError, StandardError => e
  system('logger', '-t', 'kariyon', '-p', 'user.err', "#{dir}: #{e.class}: #{e.message}")
  exit 1
end
module Kariyon
  # 毎分の cron から呼ばれる（#306）。前の回か rake の作業が終わっていなければ、この回は何もしない。
  # 飛ばした回は数えて、続いたら syslog に残す。通知は lock を外してから送る（#317）。
  # cron の行は標準エラーも捨てるので、落ちた理由はここで syslog に残す。
  begin
    deployer = Deployer.instance
    done = deployer.lock.synchronize(wait: false) do
      deployer.lock.clear_skip
      deployer.update
      true
    end
    deployer.lock.record_skip unless done
    deployer.notify_switch if done
  rescue => e
    Logger.new.error(error: e)
    exit 1
  end
end
