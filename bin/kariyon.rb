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
  # 毎分の cron から呼ばれる（#306）。前の回が終わっていなければ、この回は何もしない。
  # cron の行は標準エラーも捨てるので、落ちた理由はここで syslog に残す。
  begin
    lock_path = File.join(Deployer.instance.tmp_dir, 'kariyon.lock')
    File.open(lock_path, File::RDWR | File::CREAT, 0o644) do |lock|
      exit unless lock.flock(File::LOCK_EX | File::LOCK_NB)
      Deployer.instance.update
    end
  rescue => e
    Logger.new.error(error: e)
    exit 1
  end
end
