# frozen_string_literal: true
class OpenCollectiveController < ApplicationController
  before_action :check_octobox_io

  def callback
    transaction = Octobox::OpenCollective.load_transaction(params[:transactionIdV2])

    if valid_transaction?(transaction)
      plan = SubscriptionPlan.find_by_name('Open Collective Individual')
      subscription_purchase = SubscriptionPurchase.new(account_id: current_user.github_id,
                                                       unit_count: 1,
                                                       subscription_plan: plan,
                                                       oc_transactionid: transaction["legacyId"],
                                                       next_billing_date: Time.now + 1.month)

      if subscription_purchase.save
        redirect_to root_path, flash: {success: "Subscription updated. Remember to <a href='#{Octobox.config.app_install_url}'>install the GitHub app</a> on repositories (may require additional authority) "}
      else
        redirect_to pricing_path, flash: {error: 'There was an error with your donation, please contact support@octobox.io'}
      end
    else
      redirect_to pricing_path, flash: {error: 'There was an error with your donation, please contact support@octobox.io'}
    end
  end

  def valid_transaction?(transaction)
    return false unless transaction
    transaction.dig("toAccount", "slug") == "octobox" &&
      transaction["type"] == "CREDIT" &&
      transaction.dig("amount", "valueInCents") >= 1000 &&
      Time.parse(transaction["createdAt"]) > 1.hour.ago
  rescue ArgumentError, TypeError, NoMethodError
    false
  end
end
