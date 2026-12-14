namespace :kariyon do
  namespace :htdocs do
    # 毎分の切り替えと同じ lock を取る（#318）。公開先を消してから作り直す間に、切り替えが割り込まない。
    # ⚠ :clean と :create を前提のタスクにしない。lock がタスクごとに切れて、間に切り替えが入る
    # 通知は lock を外してから送る（#317）。
    desc 'recreate htdocs (first time only: clean removes the public dir)'
    task :init do
      deployer = Kariyon::Deployer.instance
      deployer.lock.synchronize do
        deployer.clean
        deployer.create
      end
      deployer.notify_switch
    end

    desc 'clear htdocs'
    task :clean do
      deployer = Kariyon::Deployer.instance
      deployer.lock.synchronize {deployer.clean}
    end

    desc 'create htdocs link'
    task :create do
      deployer = Kariyon::Deployer.instance
      deployer.lock.synchronize {deployer.create}
      deployer.notify_switch
    end

    desc 'update htdocs link'
    task :update do
      deployer = Kariyon::Deployer.instance
      deployer.lock.synchronize {deployer.update}
      deployer.notify_switch
    end
  end
end
